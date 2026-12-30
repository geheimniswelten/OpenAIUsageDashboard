"""Local, credential-free history and approximate cost observations."""
import datetime as dt
from contextlib import contextmanager
import json
import math
import time
import re
import sqlite3
import urllib.request
import zlib
from pathlib import Path

UTC = dt.timezone.utc
NOTE = ('Näherung nur für unterstützte Textmodell-Tokens; Organisationskosten können auch Dienste, '
        'Zusatzleistungen und Sonderverträge enthalten. Modelle, Tarife, Kontext und Modalitäten können fehlen.')
URL = 'https://developers.openai.com/api/docs/pricing.md'

def now():
    return dt.datetime.now(UTC).isoformat()

def day_of(timestamp):
    return dt.datetime.fromtimestamp(timestamp, UTC).date().isoformat()

def number(value):
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    return value if math.isfinite(value) and value >= 0 else None

def parse_prices(markdown):
    match = re.search(r'^###\s+Standard pricing data\s*$', markdown, re.M | re.I)
    if not match: return {}
    text = re.split(r'^###\s+', markdown[match.end():], maxsplit=1, flags=re.M)[0]
    result, header = {}, None
    for line in text.splitlines():
        if not line.strip().startswith('|'):
            continue
        cells = [x.strip() for x in line.strip().strip('|').split('|')]
        if cells and cells[0].lower() == 'model':
            header = [x.lower() for x in cells]
            continue
        if not header or len(cells) != len(header) or re.fullmatch(r'[-: ]+', cells[0]):
            continue
        name = re.sub(r'[*`]', '', cells[0]).split(' ')[0]
        if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._-]*', name):
            continue
        values = {}
        for h, cell in zip(header[1:], cells[1:]):
            field = None
            if 'long context' in h:
                continue
            if '30m write' in h: field = 'write_30m'
            elif '12h write' in h: field = 'write_12h'
            elif 'cached input' in h: field = 'cached'
            elif h in ('input', 'short context input'): field = 'input'
            elif h in ('output', 'short context output'): field = 'output'
            if field:
                match = re.fullmatch(r'\$?([\d,]+(?:\.\d+)?)', cell.replace('**', '').strip())
                values[field] = float(match.group(1).replace(',', '')) if match else None
        if 'input' in values and 'output' in values:
            result[name] = {k: values.get(k) for k in ('input', 'output', 'cached', 'write_30m', 'write_12h')}
    return result

class PriceBook:
    def __init__(self, data_dir):
        self.path = Path(data_dir) / 'public-prices.json'
        self.status = 'Keine Preise geladen'
        self._retry_after = 0

    def load(self, refresh=True):
        cached = {}
        try:
            cached = json.loads(self.path.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            pass
        prices = cached.get('prices', {})
        today = dt.datetime.now(UTC).date().isoformat()
        if refresh and cached.get('date') != today and time.time() >= self._retry_after:
            try:
                with urllib.request.urlopen(URL, timeout=20) as response:
                    raw = response.read(2_000_001)
                    if len(raw) > 2_000_000: raise ValueError('Preisdokument größer als 2 MB')
                    markdown = raw.decode('utf-8')
                fresh = parse_prices(markdown)
                if not fresh: raise ValueError('No Standard pricing rows recognized')
                self.path.parent.mkdir(parents=True, exist_ok=True)
                self.path.write_text(json.dumps({'date': today, 'markdown': markdown, 'prices': fresh}), encoding='utf-8')
                prices = fresh
                self.status = 'Öffentliche Standardpreise aktualisiert: ' + today
                return prices
            except (OSError, ValueError, UnicodeError) as exc:
                self._retry_after = time.time() + 3600
                self.status = 'Preisabruf fehlgeschlagen; vorhandene Preise verwendet: ' + str(exc)
                return prices
        self.status = 'Gespeicherte öffentliche Preise: ' + cached.get('date', 'nicht vorhanden')
        return prices

def estimate(rows, prices):
    total, any_known, issues = 0.0, False, set()
    for row in rows:
        model = row.get('model') or ''
        p = prices.get(model)
        if p is None:
            p = prices.get(re.sub(r'-\d{4}-\d{2}-\d{2}$', '', model))
        if not p:
            issues.add('unbekannter Modellpreis: ' + str(model)); continue
        if row.get('batch') is True or row.get('service_tier') not in (None, '', 'default', 'standard'):
            issues.add('Batch oder anderer Tarif ausgeschlossen'); continue
        if any(number(row.get(k)) not in (None, 0) for k in ('input_audio_tokens', 'output_audio_tokens', 'input_image_tokens', 'output_image_tokens')):
            issues.add('multimodale Nutzung ausgeschlossen'); continue
        token_fields = [k for k in row if k.endswith('_tokens')]
        if any(number(row[k]) is None and row[k] is not None for k in token_fields):
            issues.add('ungültige Tokenzahl'); continue
        inp, out = number(row.get('input_tokens')), number(row.get('output_tokens'))
        cached = number(row.get('input_cached_tokens'))
        w30 = number(row.get('input_cache_write_30m_tokens'))
        w12 = number(row.get('input_cache_write_12h_tokens'))
        uncached = number(row.get('input_uncached_tokens'))
        legacy_write = number(row.get('input_cache_write_tokens'))
        if cached is None: issues.add('Cache-Tokens fehlen')
        unknown_write = None
        if legacy_write is not None and w30 is None and w12 is None:
            unknown_write = legacy_write
            if legacy_write: issues.add('Cache-Schreibdauer und Preis unbekannt')
        if uncached is None and inp is not None:
            uncached = inp - (cached or 0) - (w30 or 0) - (w12 or 0) - (unknown_write or 0)
        if uncached is not None and uncached < 0:
            issues.add('ungültige Aufteilung der Eingabetokens'); continue
        for key, amount in [('input', uncached), ('output', out), ('cached', cached), ('write_30m', w30), ('write_12h', w12)]:
            if amount is None: continue
            price = number(p.get(key))
            if price is None:
                if amount != 0: issues.add('fehlender Preis ' + key + ' für ' + str(model))
                continue
            total += amount * price / 1_000_000
            any_known = True
        if inp is None and uncached is None: issues.add('Eingabetokens fehlen')
        if out is None: issues.add('Ausgabetokens fehlen')
    note = NOTE + (' Unvollständig: ' + '; '.join(sorted(issues)) + '.' if issues else ' Kontext und Modalität nur näherungsweise.')
    return (total if any_known else None), note

def derive(payload, prices):
    derived = {'costs': {}, 'usage': {}}
    for kind in derived:
        endpoint = payload.get(kind) or {}
        if not endpoint.get('ok'): continue
        for bucket in endpoint.get('data') or []:
            try: day = day_of(bucket['start_time'])
            except (KeyError, ValueError, TypeError, OSError): continue
            rows = bucket.get('results')
            if not isinstance(rows, list) or not rows: continue
            if kind == 'costs':
                values = [number((r.get('amount') or {}).get('value')) for r in rows if isinstance(r, dict)]
                valid = [v for v in values if v is not None]
                if valid:
                    derived[kind][day] = {'cost': sum(valid), 'incomplete': len(valid) != len(rows)}
            else:
                rows = [r for r in rows if isinstance(r, dict)]
                if not rows: continue
                est, note = estimate(rows, prices)
                def summed(key):
                    vals = [number(r.get(key)) for r in rows]
                    return sum(v for v in vals if v is not None) if any(v is not None for v in vals) else None
                ins, outs = summed('input_tokens'), summed('output_tokens')
                derived[kind][day] = {'estimate': est, 'estimate_note': note, 'requests': summed('num_model_requests'),
                                      'tokens': (ins or 0) + (outs or 0) if ins is not None or outs is not None else None, 'incomplete': 'Unvollständig:' in note,
                                      'signature': sorted(rows, key=lambda row: json.dumps(row, sort_keys=True))}
    return derived

class Store:
    def __init__(self, data_dir):
        self.path = Path(data_dir) / 'observations.sqlite3'
        self.path.parent.mkdir(parents=True, exist_ok=True)
        with self.connect() as db:
            db.executescript('CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL); CREATE TABLE IF NOT EXISTS samples (id INTEGER PRIMARY KEY, observed TEXT NOT NULL, payload TEXT NOT NULL, prices TEXT NOT NULL, derived TEXT NOT NULL); CREATE TABLE IF NOT EXISTS errors (id INTEGER PRIMARY KEY, observed TEXT NOT NULL, message TEXT NOT NULL);')

    @contextmanager
    def connect(self):
        db = sqlite3.connect(self.path, timeout=20)
        try:
            with db:
                yield db
        finally:
            db.close()

    def anchor_unix(self):
        with self.connect() as db:
            value = db.execute("SELECT value FROM meta WHERE key='anchor'").fetchone()
            if value: return int(value[0])
            start = dt.datetime.combine(dt.datetime.now(UTC).date() - dt.timedelta(days=34), dt.time(), UTC)
            db.execute("INSERT OR IGNORE INTO meta VALUES ('anchor', ?)", (str(int(start.timestamp())),))
            return int(db.execute("SELECT value FROM meta WHERE key='anchor'").fetchone()[0])

    def record(self, payload, prices):
        # Allowlist the bridge contract; arbitrary top-level credentials cannot enter the database.
        clean = {k: payload.get(k) for k in ('observed_at', 'range_start', 'range_end', 'costs', 'usage')}
        def scrub(value):
            if isinstance(value, dict): return {k: scrub(v) for k, v in value.items() if not re.search(r'(api.?key|authorization|secret|token_value)', str(k), re.I)}
            if isinstance(value, list): return [scrub(x) for x in value]
            if isinstance(value, str):
                value = re.sub(r'(?i)bearer\s+\S+', 'Bearer [redacted]', value)
                return re.sub(r'sk-[A-Za-z0-9_-]{12,}', '[redacted]', value)
            return value
        clean, prices = scrub(clean), scrub(prices)
        derived = derive(clean, prices)
        observed = clean.get('observed_at') or now()
        with self.connect() as db:
            # Repeated observation snapshots compress very well. Keep complete
            # source data without growing the experiment by hundreds of MB/day.
            packed = [zlib.compress(json.dumps(value).encode('utf-8'), 3) for value in (clean, prices, derived)]
            cur = db.execute('INSERT INTO samples(observed,payload,prices,derived) VALUES (?,?,?,?)', (observed, *packed))
            return cur.lastrowid

    def record_error(self, message):
        with self.connect() as db:
            db.execute('INSERT INTO errors(observed,message) VALUES (?,?)', (now(), str(message)))

    def report(self):
        with self.connect() as db:
            samples = db.execute('SELECT observed,derived FROM samples ORDER BY id').fetchall()
            errors = db.execute('SELECT observed,message FROM errors ORDER BY id DESC LIMIT 25').fetchall()
        days, changes, predictions, first_actual = {}, [], {}, set()
        last_cost_change = last_usage_change = None
        for index, (observed, raw) in enumerate(samples):
            derived = json.loads(zlib.decompress(raw) if isinstance(raw, bytes) else raw)
            for kind in ('costs', 'usage'):
                for day, value in derived[kind].items():
                    item = days.setdefault(day, {'day': day, 'cost': None, 'estimate': None, 'requests': None, 'tokens': None, 'cost_seen_at': None, 'usage_seen_at': None, 'first_cost_seen_at': None, 'first_usage_seen_at': None, 'cost_cached': True, 'usage_cached': True, 'estimate_note': NOTE, 'incomplete': True, 'delta': None})
                    seen = 'cost_seen_at' if kind == 'costs' else 'usage_seen_at'
                    first_seen = 'first_cost_seen_at' if kind == 'costs' else 'first_usage_seen_at'
                    if item[first_seen] is None: item[first_seen] = observed
                    item['_cost_index' if kind == 'costs' else '_usage_index'] = index
                    old = item.get('_' + kind)
                    signature = value['cost'] if kind == 'costs' else value.get('signature')
                    if old != signature:
                        item[seen] = observed
                        if kind == 'costs': last_cost_change = observed
                        else: last_usage_change = observed
                        qualifier = 'Nachtrag/Korrektur' if day < observed[:10] else 'Änderung am Tag'
                        changes.append(f'{observed}: {day} {kind} {qualifier}' + (' (erstmals gesehen)' if old is None else ''))
                    item['_' + kind] = signature
                    if kind == 'costs':
                        item['cost'] = value['cost']; first_actual.add(day)
                        if value.get('incomplete'): item['estimate_note'] += ' Kostendaten unvollständig.'
                    else:
                        item.update({k: value[k] for k in ('estimate', 'estimate_note', 'requests', 'tokens', 'incomplete')})
                        if day not in first_actual and value['estimate'] is not None:
                            # Prefer the first post-day sample, otherwise the latest in-day snapshot.
                            prior = predictions.get(day)
                            after_day = observed[:10] > day
                            if prior is None or not prior[3]:
                                coverage = 'Erfassung nach UTC-Tagesende.' if after_day else 'Vor UTC-Tagesende erfasst; Tageswert unvollständig.'
                                predictions[day] = (observed, value['estimate'], value['estimate_note'] + ' ' + coverage, after_day)
        result_days, comparisons = [], []
        for day in sorted(days, reverse=True):
            item = days[day]
            item['cost_cached'] = item.pop('_cost_index', -1) != len(samples)-1
            item['usage_cached'] = item.pop('_usage_index', -1) != len(samples)-1
            item.pop('_costs', None); item.pop('_usage', None)
            if item['cost'] is not None and item['estimate'] is not None: item['delta'] = item['cost'] - item['estimate']
            if day in predictions and item['cost'] is not None:
                predicted_at, amount, prediction_note, _ = predictions[day]
                delta = item['cost'] - amount
                comparisons.append({'day': day, 'predicted_at': predicted_at, 'actual_seen_at': item['first_cost_seen_at'], 'estimate': amount, 'actual': item['cost'], 'delta': delta, 'percent': delta / amount * 100 if amount else None, 'estimate_note': prediction_note})
            result_days.append(item)
        anchor = day_of(self.anchor_unix())
        costs = [d['cost'] for d in result_days if d['day'] >= anchor and d['cost'] is not None]
        changes.extend(f'{when}: Fehler: {msg}' for when, msg in reversed(errors))
        return {'samples': len(samples), 'first_observed': samples[0][0] if samples else '', 'last_observed': samples[-1][0] if samples else '', 'last_cost_change': last_cost_change, 'last_usage_change': last_usage_change, 'cost_total': sum(costs) if costs else None, 'days': result_days, 'recent_changes': sorted(changes)[-25:], 'comparisons': comparisons}
