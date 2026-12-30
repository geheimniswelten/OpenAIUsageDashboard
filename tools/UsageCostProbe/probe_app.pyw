"""Small Windows observation UI. The bridge keeps credentials out of Python."""
import csv
import ctypes
import datetime as dt
import hashlib
import json
import os
from pathlib import Path
import queue
import subprocess
import sys
import threading
import tkinter as tk
from tkinter import ttk, filedialog, messagebox

from probe_engine import Store, PriceBook, NOTE

HERE = Path(__file__).resolve().parent
DATA = Path(os.environ.get('LOCALAPPDATA', str(Path.home()))) / 'OpenAIUsageCostProbe'
BG = '#071c16'
FG = '#e5f4ed'
GREEN = '#60d7a2'
BLUE = '#59c4e6'
MUTED = '#9cbaae'

def money(value):
    return '–' if value is None else f'{value:,.4f}'.replace(',', '_').replace('.', ',').replace('_', '.')

def number(value):
    return '–' if value is None else f'{value:,}'.replace(',', '.')

def stamp(value):
    if not value:
        return '–'
    try:
        return dt.datetime.fromisoformat(value.replace('Z', '+00:00')).astimezone().strftime('%d.%m. %H:%M:%S')
    except (ValueError, AttributeError):
        return str(value)

class App:
    def __init__(self, root):
        self.root = root
        self.store = Store(DATA)
        self.book = PriceBook(DATA)
        self.events = queue.Queue()
        self.running = False
        self.busy = False
        self.closed = False
        self.next_at = None
        self.child = None
        self.report_data = {}
        root.title('API-Kostentest · Verlauf und Schätzung')
        root.geometry('1400x900')
        root.minsize(1000, 680)
        root.configure(bg=BG)
        style = ttk.Style(root)
        style.theme_use('clam')
        style.configure('.', background=BG, foreground=FG, fieldbackground=BG)
        style.configure('Treeview', background=BG, foreground=FG, fieldbackground=BG, rowheight=27)
        style.configure('Treeview.Heading', background='#173c2e', foreground=FG)
        style.map('Treeview', background=[('selected', '#245940')])
        style.configure('TButton', background='#173c2e', padding=(12, 7))
        style.map('TButton', background=[('active', '#245940')])
        outer = ttk.Frame(root, padding=16)
        outer.pack(fill='both', expand=True)
        ttk.Label(outer, text='API-Kostentest', font=('Segoe UI', 19, 'bold')).pack(anchor='w')
        ttk.Label(outer, text='Unabhängige Messhistorie · Tage in UTC · Zeitstempel in Ortszeit', foreground=MUTED).pack(anchor='w', pady=(0, 10))
        controls = ttk.Frame(outer)
        controls.pack(fill='x')
        self.toggle = ttk.Button(controls, text='Messung starten', command=self.toggle_run)
        self.toggle.pack(side='left')
        self.once = ttk.Button(controls, text='Jetzt abfragen', command=self.sample)
        self.once.pack(side='left', padx=8)
        ttk.Label(controls, text='Intervall (Minuten):').pack(side='left', padx=(12, 4))
        self.interval = tk.StringVar(value='5')
        ttk.Spinbox(controls, from_=1, to=60, width=5, textvariable=self.interval).pack(side='left')
        ttk.Button(controls, text='CSV exportieren', command=self.export).pack(side='right')
        ttk.Button(controls, text='Datenordner', command=lambda: os.startfile(str(DATA))).pack(side='right', padx=8)
        self.status = tk.StringVar(value='Bereit')
        ttk.Label(outer, textvariable=self.status, foreground=GREEN).pack(anchor='w', pady=(10, 4))
        self.stats = tk.StringVar()
        ttk.Label(outer, textvariable=self.stats, foreground=MUTED, wraplength=1300).pack(anchor='w')
        self.change_stats = tk.StringVar()
        ttk.Label(outer, textvariable=self.change_stats, foreground=MUTED).pack(anchor='w', pady=(0, 8))
        self.chart = tk.Canvas(outer, height=235, background=BG, highlightthickness=1, highlightbackground='#245940')
        self.chart.pack(fill='x')
        self.chart.bind('<Configure>', lambda _: self.draw_chart())
        tabs = ttk.Notebook(outer)
        tabs.pack(fill='both', expand=True, pady=10)
        frame = ttk.Frame(tabs)
        tabs.add(frame, text='Tageswerte')
        self.daily = self.tree(frame, [
            ('day', 'Tag (UTC)', 96), ('cost', 'API gesamt $', 108),
            ('estimate', '≈ Tokenkosten $', 125), ('requests', 'Anfragen', 80),
            ('tokens', 'Token', 116), ('cost_seen', 'Kosten geändert', 140),
            ('usage_seen', 'Nutzung geändert', 140), ('note', 'Datenstand / Abdeckung', 390)])
        comparison = ttk.Frame(tabs)
        tabs.add(comparison, text='Frühere Schätzung ↔ spätere Kosten')
        ttk.Label(comparison, text='Füllt sich nach späteren Kostenmeldungen: zuvor gespeicherte Schätzung ↔ API-Gesamtkosten. Gesamtkosten können weitere Dienste enthalten.',
                  foreground=MUTED, wraplength=1250).pack(anchor='w', padx=5, pady=7)
        self.comparison = self.tree(comparison, [
            ('day', 'Tag', 96), ('predicted', 'Schätzung vom', 155), ('actual_seen', 'Kosten erkannt', 155),
            ('estimate', '≈ Schätzung $', 135), ('actual', 'API gesamt $', 135),
            ('delta', 'Differenz $', 125), ('pct', 'Differenz %', 110), ('note', 'Abdeckung der Schätzung', 400)])
        changes_frame = ttk.Frame(tabs)
        tabs.add(changes_frame, text='Beobachtete Änderungen')
        self.changes = tk.Text(changes_frame, background=BG, foreground=FG, font=('Consolas', 10), wrap='word')
        self.changes.pack(fill='both', expand=True)
        note = ('≈ Schätzung: unterstützte Modell-Token, keine vollständige Abrechnung. Fehlende Werte bleiben unbekannt. '
                'Nachmeldungen werden ihrem UTC-Tag zugeordnet. Ein Abrufzeitpunkt ist kein Aktualitätsnachweis für die API-Daten. '
                'Die Messung läuft nur bei geöffnetem Testfenster; Schließen beendet sie.')
        ttk.Label(outer, text=note, foreground=MUTED, wraplength=1300).pack(fill='x')
        root.protocol('WM_DELETE_WINDOW', self.close)
        self.refresh()
        self.root.after(200, self.tick)
        if '--no-start' not in sys.argv:
            self.root.after(500, self.toggle_run)

    def tree(self, parent, columns):
        pane = ttk.Frame(parent)
        pane.pack(fill='both', expand=True)
        table = ttk.Treeview(pane, columns=[c[0] for c in columns], show='headings')
        for key, title, width in columns:
            table.heading(key, text=title)
            table.column(key, width=width, minwidth=60, stretch=(key == 'note'), anchor='w' if key in ('day', 'note') else 'e')
        y = ttk.Scrollbar(pane, orient='vertical', command=table.yview)
        x = ttk.Scrollbar(pane, orient='horizontal', command=table.xview)
        table.configure(yscrollcommand=y.set, xscrollcommand=x.set)
        table.grid(row=0, column=0, sticky='nsew')
        y.grid(row=0, column=1, sticky='ns')
        x.grid(row=1, column=0, sticky='ew')
        pane.rowconfigure(0, weight=1)
        pane.columnconfigure(0, weight=1)
        return table

    def toggle_run(self):
        self.running = not self.running
        self.toggle.configure(text='Messung stoppen' if self.running else 'Messung starten')
        if self.running:
            self.next_at = dt.datetime.now()
        else:
            self.status.set('Messung angehalten · Historie bleibt gespeichert')

    def tick(self):
        if self.closed:
            return
        try:
            while True:
                event, value = self.events.get_nowait()
                if event == 'done':
                    self.busy = False
                    self.once.configure(state='normal')
                    self.refresh()
                    self.status.set(value)
                    try:
                        minutes = max(1, min(60, float(self.interval.get().replace(',', '.'))))
                    except ValueError:
                        minutes = 5
                    self.next_at = dt.datetime.now() + dt.timedelta(minutes=minutes)
                elif event == 'status':
                    self.status.set(value)
        except queue.Empty:
            pass
        if self.running and not self.busy and self.next_at and dt.datetime.now() >= self.next_at:
            self.sample()
        self.root.after(250, self.tick)

    def sample(self):
        if self.busy or self.closed:
            return
        self.busy = True
        self.once.configure(state='disabled')
        self.status.set('API-Daten werden gelesen …')
        threading.Thread(target=self.worker, daemon=True).start()

    def worker(self):
        status = ''
        try:
            store = Store(DATA)
            command = [str(HERE / 'UsageCostProbe.exe'), '--sample', '--start-unix', str(store.anchor_unix())]
            self.child = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                          creationflags=subprocess.CREATE_NO_WINDOW)
            try:
                out, err = self.child.communicate(timeout=180)
            except subprocess.TimeoutExpired:
                self.child.kill()
                self.child.communicate()
                raise RuntimeError('Abfrage nach drei Minuten abgebrochen')
            payload = json.loads(out.decode('utf-8-sig'))
            if self.child.returncode or 'error' in payload:
                raise RuntimeError(payload.get('error', 'Datenerfassung fehlgeschlagen'))
            self.events.put(('status', 'Preise und vorläufige Tokenkosten werden abgeglichen …'))
            prices = self.book.load(refresh=True)
            store.record(payload, prices)
            failures = [name + ': ' + str(payload[name].get('error', 'keine Daten'))
                        for name in ('costs', 'usage') if not payload.get(name, {}).get('ok')]
            status = ('Teilabruf · ' + ' | '.join(failures)) if failures else 'Messung gespeichert · ' + stamp(payload.get('observed_at'))
            status += ' · Preise: ' + str(self.book.status)
        except Exception as e:
            status = 'Abfrage fehlgeschlagen: ' + str(e)
            try:
                Store(DATA).record_error(str(e))
            except Exception:
                pass
        finally:
            self.child = None
            self.events.put(('done', status))

    def refresh(self):
        try:
            r = self.store.report()
        except Exception as e:
            self.status.set('Historie konnte nicht gelesen werden: ' + str(e))
            return
        self.report_data = r
        # Keep calendar gaps visible even if both endpoints returned no rows.
        by_day = {row['day']: row for row in r.get('days', [])}
        start = dt.datetime.fromtimestamp(self.store.anchor_unix(), dt.timezone.utc).date()
        today = dt.datetime.now(dt.timezone.utc).date()
        r['days'] = [by_day.get((today-dt.timedelta(days=i)).isoformat(),
            {'day': (today-dt.timedelta(days=i)).isoformat(), 'cost': None, 'estimate': None,
             'requests': None, 'tokens': None, 'estimate_note': 'Keine Werte beobachtet'})
            for i in range((today-start).days+1)]
        self.stats.set(f"Messungen: {r.get('samples', 0)}  ·  Beginn: {stamp(r.get('first_observed'))}  ·  Letzter Abruf: {stamp(r.get('last_observed'))}  ·  API-Summe im festen Messzeitraum: {money(r.get('cost_total'))} $")
        self.change_stats.set(f"Letzte beobachtete Kostenänderung: {stamp(r.get('last_cost_change'))}  ·  Nutzungsänderung: {stamp(r.get('last_usage_change'))}")
        self.daily.delete(*self.daily.get_children())
        for row in r.get('days', []):
            notes = []
            if row.get('cost') is None: notes.append('Kosten noch nicht gemeldet')
            elif row.get('cost_cached'): notes.append('Kosten aus früherem Abruf')
            if row.get('usage_cached') and row.get('requests') is not None: notes.append('Nutzung aus früherem Abruf')
            if row.get('estimate_note'): notes.append(row['estimate_note'].replace(NOTE, 'Tokenkostennäherung; weitere Dienste nicht enthalten.'))
            self.daily.insert('', 'end', values=(row['day'], money(row.get('cost')), money(row.get('estimate')),
                number(row.get('requests')), number(row.get('tokens')), stamp(row.get('cost_seen_at')),
                stamp(row.get('usage_seen_at')), ' · '.join(notes)))
        self.comparison.delete(*self.comparison.get_children())
        for row in r.get('comparisons', []):
            self.comparison.insert('', 'end', values=(row['day'], stamp(row.get('predicted_at')), stamp(row.get('actual_seen_at')),
                money(row.get('estimate')), money(row.get('actual')), money(row.get('delta')), money(row.get('percent')), row.get('estimate_note', '')))
        self.changes.configure(state='normal')
        self.changes.delete('1.0', 'end')
        self.changes.insert('end', '\n'.join(str(v) for v in r.get('recent_changes', [])))
        self.changes.configure(state='disabled')
        self.draw_chart()

    def draw_chart(self):
        self.chart.delete('all')
        w = max(self.chart.winfo_width(), 500)
        self.chart.create_text(12, 14, anchor='w', fill=MUTED, text='Grün: gemeldete Kosten  ·  Schraffiert: ≈ Tokenkostenschätzung bei fehlenden Kosten  ·  Blau: Anfragen, eigene Skala')
        rows = list(reversed(self.report_data.get('days', [])[:14]))
        if not rows:
            self.chart.create_text(w/2, 110, fill=FG, text='Noch keine Messungen gespeichert')
            return
        values = [r.get('cost') if r.get('cost') is not None else r.get('estimate') for r in rows]
        vmax = max([v for v in values if v is not None] + [0.01])
        rmax = max([r.get('requests') or 0 for r in rows] + [1])
        dx = (w-30)/len(rows)
        for i, (row, value) in enumerate(zip(rows, values)):
            x = 20+i*dx
            if value is not None:
                y = 198 - 145*max(0,value)/vmax
                self.chart.create_rectangle(x, y, x+dx*.53, 198, fill=GREEN, outline=GREEN)
                if row.get('cost') is None:
                    self.chart.create_rectangle(x, y, x+dx*.53, 198, fill=BG, stipple='gray50', outline=GREEN)
                label = ('≈' if row.get('cost') is None else '') + f'{value:.2f}'
            else:
                label = '–'
            if row.get('requests') is not None:
                self.chart.create_rectangle(x+dx*.62, 198-145*row['requests']/rmax, x+dx*.72, 198, fill=BLUE, outline=BLUE)
            self.chart.create_text(x+dx*.35, 40, text=label, fill=GREEN)
            self.chart.create_text(x+dx*.35, 215, text=row['day'][8:10]+'.'+row['day'][5:7]+'.', fill=MUTED)

    def export(self):
        path = filedialog.asksaveasfilename(title='Tageswerte exportieren', defaultextension='.csv',
            initialfile='API-Kostentest-'+dt.date.today().isoformat()+'.csv', filetypes=[('CSV', '*.csv')])
        if not path:
            return
        rows = self.report_data.get('days', [])
        keys = ['day', 'cost', 'estimate', 'requests', 'tokens', 'cost_seen_at', 'usage_seen_at', 'cost_cached', 'usage_cached', 'estimate_note']
        with open(path, 'w', newline='', encoding='utf-8-sig') as f:
            writer = csv.DictWriter(f, fieldnames=keys, extrasaction='ignore', delimiter=';')
            writer.writeheader()
            writer.writerows(rows)

    def close(self):
        self.closed = True
        self.running = False
        if self.child and self.child.poll() is None:
            self.child.terminate()
        self.root.destroy()

def main():
    DATA.mkdir(parents=True, exist_ok=True)
    kernel = ctypes.WinDLL('kernel32', use_last_error=True)
    kernel.CreateMutexW.restype = ctypes.c_void_p
    name = 'Local\\OpenAIUsageCostProbe-' + hashlib.sha256(str(DATA).lower().encode()).hexdigest()[:16]
    mutex = kernel.CreateMutexW(None, False, name)
    if ctypes.get_last_error() == 183:
        ctypes.windll.user32.MessageBoxW(None, 'Der API-Kostentest läuft bereits.', 'API-Kostentest', 0x40)
        return
    root = tk.Tk()
    app = App(root)
    try:
        root.mainloop()
    finally:
        kernel.CloseHandle.argtypes = [ctypes.c_void_p]
        kernel.CloseHandle(mutex)

if __name__ == '__main__':
    main()
