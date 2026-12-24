'use client';
import { useEffect, useState } from 'react';
import { Printer } from 'lucide-react';
import { useStore } from '@/lib/store';
import { minutesSince, time } from '@/lib/format';
import { printTicket } from '@/lib/print';
import { Btn, cx, Empty } from '@/ui/kit';
/** Yeni gelen siparişler; ayarlanan süre dolunca kendiliğinden kalkar. Durum takibi yoktur. */
export default function Orders() {
  const orders = useStore((s) => s.orders), stations = useStore((s) => s.stations), mins = useStore((s) => s.settings.order_show_minutes); const [st, setSt] = useState(() => localStorage.getItem('miel-station') ?? ''); const [now, setNow] = useState(Date.now);
  useEffect(() => { const t = setInterval(() => setNow(Date.now()), 5000); return () => clearInterval(t); }, []);
  const list = Object.values(orders).flatMap((o) => o.batches.filter((b) => now - Date.parse(b.at) < mins * 60000).map((b) => ({ o, b, items: b.items.filter((i) => i.status !== 'cancelled' && (!st || i.station_id === st)) }))).filter((x) => x.items.length).sort((a, z) => z.b.at.localeCompare(a.b.at));
  return <div className="flex h-full flex-col"><div className="noscroll flex shrink-0 items-center gap-1.5 overflow-x-auto px-4 py-3 md:px-5">{[{ id: '', name: 'Tümü' }, ...stations.filter((x) => x.active)].map((x) => <button key={x.id} aria-pressed={st === x.id} onClick={() => { setSt(x.id); localStorage.setItem('miel-station', x.id); }} className={cx('min-h-10 shrink-0 rounded-md px-3.5', st === x.id ? 'bg-gold font-semibold text-[#17130b]' : 'bg-card text-mute hover:text-ink')}>{x.name}</button>)}<span className="ml-auto hidden shrink-0 pl-4 text-sm text-mute md:block">Siparişler {mins} dakika sonra kalkar</span></div>
    <div className="scroll min-h-0 flex-1 px-4 pb-5 md:px-5">{!list.length ? <Empty>Son {mins} dakikada sipariş yok.</Empty> : <div className="grid items-start gap-3 sm:grid-cols-[repeat(auto-fill,minmax(280px,1fr))]">{list.map(({ o, b, items }) => { const m = minutesSince(b.at, now); return <article key={b.id} className={cx('rounded-md p-4', m < 1 ? 'bg-[#3a2e19]' : 'bg-card')}><header className="mb-2 flex items-start gap-3"><div className="min-w-0 flex-1"><h2 className="num text-[28px] leading-none">{o.label}</h2><p className="mt-1 truncate text-sm text-mute">{time(b.at)} · {b.by}</p></div><span className="num pt-1 text-mute">{m < 1 ? 'şimdi' : `${m} dk`}</span><Btn v="ghost" size="sm" className="-mt-1 -mr-2 !px-2.5" title="Yeniden yazdır" onClick={() => printTicket(o, b, st || undefined)}><Printer size={18} /></Btn></header>
      <ul>{items.map((i) => <li key={i.id} className="flex items-start gap-3 py-1"><span className="num w-8 text-xl leading-snug text-gold">{i.qty}x</span><span><span className="block text-[17px] font-medium">{i.name}</span>{i.options.length > 0 && <span className="block text-mute">{i.options.map((x) => x.name).join(', ')}</span>}{i.note && <span className="block font-medium text-warn">{i.note}</span>}</span></li>)}</ul></article>; })}</div>}</div></div>;
}
