'use client';
import { Bar, BarChart, CartesianGrid, Cell, ResponsiveContainer, Tooltip, XAxis, YAxis } from 'recharts';
import { num, tl } from '@/lib/format';
const axis = { fill: '#A5A19A', fontSize: 13 }; const tip = { contentStyle: { background: '#252525', border: '1px solid #3a3835', borderRadius: 8, color: '#F5F1E9' }, labelStyle: { color: '#A5A19A' }, itemStyle: { color: '#F5F1E9' }, cursor: { fill: 'rgba(255,255,255,.05)' } };
const short = (v: number) => (v >= 100000000 ? `${num(Math.round(v / 1000000) * 10000)} bin` : num(v));
export function SalesBars({ data, second, height = 230 }: { data: { key: string; sales: number; expenses?: number; orders?: number }[]; second?: boolean; height?: number }) {
  return <div style={{ height }}><ResponsiveContainer width="100%" height="100%"><BarChart data={data} margin={{ top: 8, right: 4, left: 4, bottom: 0 }} barGap={2} barCategoryGap="22%"><CartesianGrid vertical={false} stroke="#2a2927" /><XAxis dataKey="key" tick={axis} tickLine={false} axisLine={{ stroke: '#3a3835' }} minTickGap={14} /><YAxis tick={axis} tickLine={false} axisLine={false} tickFormatter={short} width={64} />
    <Tooltip {...tip} formatter={(v, n, p) => [tl(Number(v)) + (n === 'Satış' && p.payload.orders != null ? ` · ${p.payload.orders} sipariş` : ''), n]} /><Bar dataKey="sales" name="Satış" fill="#D6AD62" radius={[3, 3, 0, 0]} maxBarSize={42} isAnimationActive={false} />{second && <Bar dataKey="expenses" name="Gider" fill="#6FA8E8" radius={[3, 3, 0, 0]} maxBarSize={42} isAnimationActive={false} />}</BarChart></ResponsiveContainer>
    {second && <p className="mt-1 flex gap-5 text-sm text-mute"><span className="flex items-center gap-2"><i className="size-2.5 rounded-sm bg-[#D6AD62]" />Satış</span><span className="flex items-center gap-2"><i className="size-2.5 rounded-sm bg-[#6FA8E8]" />Gider ve alımlar</span></p>}</div>;
}
/** Oran çubukları: etiket ve değer her zaman yazılı, renge bağlı değil. */
export function Shares({ rows }: { rows: { name: string; value: number; sub?: string }[] }) {
  const max = Math.max(1, ...rows.map((r) => r.value)), sum = rows.reduce((a, r) => a + r.value, 0) || 1;
  return <ul className="grid gap-3">{rows.map((r) => <li key={r.name}><div className="flex justify-between gap-3"><span className="truncate">{r.name}{r.sub && <span className="text-mute"> · {r.sub}</span>}</span><span className="num shrink-0">{tl(r.value)}<span className="ml-2 inline-block w-11 text-right text-mute">%{Math.round((r.value / sum) * 100)}</span></span></div><div className="mt-1 h-1.5 rounded-full bg-panel"><div className="h-full rounded-full bg-gold" style={{ width: `${(Math.max(0, r.value) / max) * 100}%` }} /></div></li>)}</ul>;
}
export { Cell };
