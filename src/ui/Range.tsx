'use client';
import { useState } from 'react';
import { addDays, today } from '@/lib/format';
import { useStore } from '@/lib/store';
import { cx } from './kit';
export interface R { from: string; to: string }
export function useRange(init: 'day' | 'week' | 'month' = 'day'): [R, React.ReactNode] {
  const t = today(useStore((s) => s.settings.day_start_hour)); const wd = (new Date(t + 'T12:00:00Z').getUTCDay() + 6) % 7;
  const presets: [string, string, R][] = [['day', 'Bugün', { from: t, to: t }], ['yest', 'Dün', { from: addDays(t, -1), to: addDays(t, -1) }], ['week', 'Bu hafta', { from: addDays(t, -wd), to: t }], ['month', 'Bu ay', { from: t.slice(0, 8) + '01', to: t }], ['year', 'Bu yıl', { from: t.slice(0, 4) + '-01-01', to: t }]];
  const [k, setK] = useState<string>(init); const [c, setC] = useState<R>({ from: t, to: t }); const r = k === 'custom' ? c : presets.find((p) => p[0] === k)![2];
  return [r, <div key="r" className="flex flex-wrap items-center gap-1.5">{presets.map(([id, l]) => <button key={id} aria-pressed={k === id} onClick={() => setK(id)} className={cx('min-h-10 rounded-md px-3', k === id ? 'bg-panel text-ink' : 'text-mute hover:text-ink')}>{l}</button>)}
    <input type="date" aria-label="Başlangıç" className="field !w-auto !min-h-10 !py-1" value={r.from} max={r.to} onChange={(e) => { if (e.target.value) { setC({ from: e.target.value, to: r.to < e.target.value ? e.target.value : r.to }); setK('custom'); } }} /><input type="date" aria-label="Bitiş" className="field !w-auto !min-h-10 !py-1" value={r.to} min={r.from} onChange={(e) => { if (e.target.value) { setC({ from: r.from, to: e.target.value }); setK('custom'); } }} /></div>];
}
