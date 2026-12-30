import datetime as dt
import tempfile
import unittest
from probe_engine import Store, estimate, parse_prices

PRICES = {'gpt-x': {'input': 2, 'output': 4, 'cached': 0.5, 'write_30m': 3, 'write_12h': 5}}
DAY = int(dt.datetime.now(dt.timezone.utc).replace(hour=0, minute=0, second=0, microsecond=0).timestamp()) - 86400

def payload(at, costs=None, usage=None):
    def endpoint(rows):
        return {'ok': rows is not None, 'data': [{'start_time': DAY, 'end_time': DAY + 86400, 'results': rows}] if rows is not None else [], 'error': ''}
    return {'observed_at': at, 'range_start': DAY, 'range_end': DAY + 172800, 'costs': endpoint(costs), 'usage': endpoint(usage)}

def cost(n): return [{'amount': {'value': n}, 'line_item': 'test'}]
def use(n=100): return [{'model': 'gpt-x', 'input_tokens': n, 'input_cached_tokens': 20, 'output_tokens': 10, 'num_model_requests': 1}]

class ProbeTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.store = Store(self.tmp.name)

    def test_pricing_only_standard(self):
        md = '### Standard pricing data\n| Model | Input | Output | Cached input |\n|---|---|---|---|\n| gpt-x | $2 | $4 | $0.5 |\n### Batch\n| Model | Input | Output | Cached input |\n| gpt-x | $1 | $2 | $0.25 |'
        self.assertEqual(parse_prices(md)['gpt-x']['input'], 2)

    def test_cached_and_write_arithmetic(self):
        rows = [{'model': 'gpt-x-2026-01-02', 'input_tokens': 100, 'input_cached_tokens': 20, 'input_cache_write_30m_tokens': 10, 'input_cache_write_12h_tokens': 5, 'output_tokens': 10}]
        amount, note = estimate(rows, PRICES)
        self.assertAlmostEqual(amount, (65*2+20*.5+10*3+5*5+10*4)/1e6)
        self.assertIsNone(estimate([{'model': 'gpt-x-mini', 'input_tokens': 100}], PRICES)[0])

    def test_zero_missing_and_partial_failures(self):
        self.store.record(payload('2026-12-10T01:00:00Z', cost(0), use()), PRICES)
        self.store.record(payload('2026-12-10T02:00:00Z', None, []), PRICES)
        d = self.store.report()['days'][0]
        self.assertEqual(d['cost'], 0)
        self.assertTrue(d['cost_cached'])
        self.assertTrue(d['usage_cached'])
        self.assertIsNotNone(d['estimate'])

    def test_cumulative_and_backfill(self):
        for i, amount in enumerate((2, 2, 3)):
            self.store.record(payload(f'2099-12-10T0{i}:00:00Z', cost(amount), use()), PRICES)
        r = self.store.report()
        self.assertEqual(r['cost_total'], 3)
        self.assertEqual(r['last_cost_change'], '2099-12-10T02:00:00Z')
        self.assertTrue(any('Nachtrag/Korrektur' in x for x in r['recent_changes']))

    def test_fixed_anchor_restart_and_frozen_prediction(self):
        anchor = self.store.anchor_unix()
        self.assertEqual(anchor, Store(self.tmp.name).anchor_unix())
        self.store.record(payload('2026-12-10T01:00:00Z', None, use(100)), PRICES)
        self.store.record(payload('2026-12-10T02:00:00Z', None, use(200)), PRICES)
        self.store.record(payload('2026-12-10T03:00:00Z', cost(5), use(300)), PRICES)
        self.store.record(payload('2026-12-10T04:00:00Z', cost(6), None), PRICES)
        r = Store(self.tmp.name).report()
        c = r['comparisons'][0]
        self.assertEqual(c['predicted_at'], '2026-12-10T02:00:00Z')
        self.assertAlmostEqual(c['estimate'], estimate(use(200), PRICES)[0])
        self.assertEqual(c['actual'], 6)
        self.assertEqual(c['actual_seen_at'], '2026-12-10T03:00:00Z')

    def test_standard_pricing_bounds(self):
        table = '| Model | Input | Output | Cached input |\n|---|---|---|---|\n'
        md = '### Other\n' + table + '| before | $1 | $2 | $1 |\n### Standard pricing data\n' + table + '| gpt-x | $2 | $4 | $1 |\n### Other section\n' + table + '| after | $1 | $2 | $1 |'
        self.assertEqual(list(parse_prices(md)), ['gpt-x'])

    def test_legacy_write_and_invalid_numbers(self):
        row = {'model': 'gpt-x', 'input_tokens': 100, 'input_cache_write_tokens': 20, 'output_tokens': 0}
        value, note = estimate([row], PRICES)
        self.assertAlmostEqual(value, 80 * 2 / 1e6)
        self.assertIn('Cache-Schreibdauer', note)
        self.assertIn('Cache-Tokens fehlen', note)
        self.assertIsNone(estimate([dict(row, input_tokens=-1)], PRICES)[0])
        self.assertIsNone(estimate([dict(row, input_tokens=float('nan'))], PRICES)[0])
        self.store.record(payload('2099-12-10T01:00:00Z', cost(float('inf')), None), PRICES)
        self.assertIsNone(self.store.report()['cost_total'])

    def test_latest_change_and_prediction_after_day(self):
        day = dt.datetime.fromtimestamp(DAY, dt.timezone.utc).date()
        tomorrow = (day + dt.timedelta(days=1)).isoformat()
        today = day.isoformat()
        self.store.record(payload(today + 'T09:00:00Z', None, use(100)), PRICES)
        self.store.record(payload(tomorrow + 'T01:00:00Z', None, use(200)), PRICES)
        self.store.record(payload(tomorrow + 'T02:00:00Z', None, use(300)), PRICES)
        self.store.record(payload(tomorrow + 'T03:00:00Z', cost(1), None), PRICES)
        self.store.record(payload(tomorrow + 'T04:00:00Z', cost(2), None), PRICES)
        report = self.store.report()
        self.assertEqual(report['days'][0]['cost_seen_at'], tomorrow + 'T04:00:00Z')
        self.assertEqual(report['comparisons'][0]['actual_seen_at'], tomorrow + 'T03:00:00Z')
        self.assertEqual(report['comparisons'][0]['predicted_at'], tomorrow + 'T01:00:00Z')

    def test_simultaneous_observation_is_not_prediction(self):
        self.store.record(payload('2026-12-10T01:00:00Z', cost(1), use()), PRICES)
        self.assertEqual(self.store.report()['comparisons'], [])

if __name__ == '__main__': unittest.main()
