'use client';
import { useMemo, useState } from 'react';
import { AlarmClock, ChefHat, CloudOff, ReceiptText } from 'lucide-react';
import { useCan, useStore } from '@/lib/store';
import { dur, minutesSince, num, time, tl } from '@/lib/format';
import { go } from '@/lib/nav';
import type { Order, Table } from '@/lib/types';
import { cx } from '@/ui/kit';
import { cartTotal } from '@/ui/Picker';

type S = 'empty' | 'busy' | 'bill' | 'partial';
const tone: Record<S, string> = { empty: 'bg-[#1b1b1b] text-[#8f8b84] hover:bg-card', busy: 'bg-[#3a2e19] hover:bg-[#46371e]', bill: 'bg-[#5a3010] hover:bg-[#693913]', partial: 'bg-[#1b3450] hover:bg-[#21405f]' };
const hue: Record<S, string> = { empty: '', busy: 'text-gold2', bill: 'text-[#ffbd85]', partial: 'text-[#a9cff8]' };
export default function Floor() {
  const orders = useStore((s) => s.orders), tables = useStore((s) => s.tables), groups = useStore((s) => s.groups), out = useStore((s) => s.outbox), me = useStore((s) => s.profile)!, now = useStore((s) => s.now), long = useStore((s) => s.settings.long_open_minutes), reg = useStore((s) => s.register); const rev = useCan('revenue.view');
  const [f, setF] = useState<'all' | 'open' | 'mine' | 'bill'>('all');
  const by = useMemo(() => { const m = new Map<string, Order>(); Object.values(orders).forEach((o) => { if (o.status === 'open' && o.table_id) m.set(o.table_id, o); }); return m; }, [orders]);
  const open = [...by.values()], mine = open.filter((o) => o.opened_by === me.id), bill = open.filter((o) => o.bill || o.paid > 0); const show = (t: Table) => { const o = by.get(t.id); return f === 'all' || (o && (f === 'open' || (f === 'mine' ? o.opened_by === me.id : o.bill || o.paid > 0))); };
  const wait = open.reduce((a, o) => a + o.remaining, 0), kitchen = Object.values(orders).flatMap((o) => o.batches).filter((b) => b.items.some((i) => i.status === 'new' || i.status === 'preparing')).length;
  return <div className="flex h-full flex-col">
    <div className="flex shrink-0 flex-wrap items-center gap-x-6 gap-y-2 px-4 pt-3 pb-1 md:px-5">
      <div className="noscroll -mx-4 flex max-w-[100vw] gap-1.5 overflow-x-auto px-4 md:mx-0 md:px-0">{([['all', 'Tümü', tables.length], ['open', 'Dolu', open.length], ['mine', 'Benim hesaplarım', mine.length], ['bill', 'Ödeme bekleyen', bill.length]] as const).map(([k, l, n]) => <button key={k} aria-pressed={f === k} onClick={() => setF(k)} className={cx('flex min-h-10 shrink-0 items-center gap-2 rounded-md px-3.5', f === k ? 'bg-panel text-ink' : 'text-mute hover:text-ink')}>{l}<span className="num">{n}</span></button>)}</div>
      <dl className="ml-auto hidden items-baseline gap-6 md:flex">{([['Açık hesap', tl(wait)], ...(rev && reg?.session && !reg.session.blind ? [['Nakit', tl(reg.session.cash_sales)], ['Kart', tl(reg.session.card_total)], ['Yemek kartı', tl(reg.session.meal_total)]] : []), ['Hazırlanan', String(kitchen)]] as string[][]).map(([l, v]) => <div key={l} className="flex items-baseline gap-2"><dt className="text-sm text-mute">{l}</dt><dd className="num text-lg">{v}</dd></div>)}</dl>
    </div>
    <div className="scroll min-h-0 flex-1 px-4 pt-2 pb-4 md:px-5">
      <div className="flex min-h-full flex-col gap-4 md:gap-3">{groups.map((g) => { const l = tables.filter((t) => t.group_id === g.id && show(t)); if (!l.length) return null; return <section key={g.id} aria-label={`${g.name} grubu`} className="md:flex md:max-h-52 md:min-h-[118px] md:flex-1 md:gap-3">
        <h2 className="num mb-1.5 flex shrink-0 items-baseline gap-2 text-mute md:mb-0 md:w-6 md:flex-col md:items-start md:pt-2 md:text-2xl"><span>{g.name}</span><span className="text-sm font-normal md:hidden">grubu</span></h2>
        <div className="grid flex-1 grid-cols-3 gap-2 md:auto-rows-fr md:grid-cols-[repeat(auto-fit,minmax(118px,1fr))] xl:grid-cols-8">{l.map((t) => <Card key={t.id} t={t} o={by.get(t.id)} pend={out.filter((p) => p.table_id === t.id)} now={now} long={long} />)}</div></section>; })}
        {f !== 'all' && !tables.some(show) && <p className="py-16 text-center text-mute">{f === 'mine' ? 'Açtığınız açık hesap yok.' : 'Bu filtrede masa yok.'}</p>}</div>
    </div></div>;
}
function Card({ t, o, pend, now, long }: { t: Table; o?: Order; pend: { items: Parameters<typeof cartTotal>[0] }[]; now: number; long: number }) {
  const s: S = !o ? (pend.length ? 'busy' : 'empty') : o.paid > 0 ? 'partial' : o.bill ? 'bill' : 'busy'; const mins = o ? minutesSince(o.opened_at, now) : 0, late = o && mins >= long; const items = o?.batches.flatMap((b) => b.items) ?? []; const prep = items.filter((i) => i.status === 'new' || i.status === 'preparing').length, ready = items.filter((i) => i.status === 'ready').length; const ps = pend.reduce((a, p) => a + cartTotal(p.items), 0);
  const label = o ? `${t.name}, kalan ${tl(o.remaining)}, ${o.waiter}, ${{ empty: '', busy: 'dolu', bill: 'hesap istedi', partial: 'kısmi ödendi' }[s]}` : `${t.name}, boş`;
  return <button onClick={() => go(`/masalar/${t.id}`)} aria-label={label} data-table={t.name} data-state={s} className={cx('relative flex min-h-[104px] min-w-0 flex-col overflow-hidden rounded-md p-2.5 text-left transition-colors active:scale-[.985] md:p-3', tone[s])}>
    <span className="flex w-full items-start justify-between gap-1"><span className={cx('num text-[25px] leading-none', hue[s])}>{t.name}</span>{o && <span className={cx('flex items-center gap-1 text-[13px]', late ? 'rounded-sm bg-[#7a2a20] px-1.5 text-white' : 'opacity-85')} title={`Açılış ${time(o.opened_at)}`}>{late && <AlarmClock size={13} />}<span className="num">{late ? dur(mins) : time(o.opened_at)}</span></span>}</span>
    {o || pend.length ? <><span className="num mt-auto pt-1.5 text-[21px] leading-tight">{num((o?.remaining ?? 0) + ps)}<span className="text-[13px] font-normal opacity-75"> TL{o && o.paid > 0 ? ' kaldı' : ''}</span></span>
      {o && o.paid > 0 && <span className="mt-1 block w-full"><span className="block h-1 overflow-hidden rounded-full bg-black/35"><span className="block h-full bg-info" style={{ width: `${(o.paid / o.total) * 100}%` }} /></span><span className="mt-1 block truncate text-[12.5px] opacity-85">{num(o.paid)} / {num(o.total)} ödendi</span></span>}
      <span className="mt-1 flex w-full items-center gap-1.5 text-[13px] opacity-90"><span className="min-w-0 flex-1 truncate">{o ? o.waiter.split(' ')[0] : ''}{o && o.last_at.slice(0, 16) !== o.opened_at.slice(0, 16) && <span className="hidden opacity-75 2xl:inline"> · son {time(o.last_at)}</span>}</span>
        {pend.length > 0 && <CloudOff size={15} aria-label="Gönderilmeyi bekliyor" className="text-warn" />}{o?.bill && <ReceiptText size={15} aria-label="Hesap istendi" />}{ready > 0 && <span className="rounded-sm bg-[#2c6a45] px-1.5 text-white" title="Hazır">{ready} ✓</span>}{!ready && prep > 0 && <span className="flex items-center gap-1" title={`${prep} ürün hazırlanıyor`}><ChefHat size={14} />{prep}</span>}</span></>
      : <span className="mt-auto text-[13px]">Boş</span>}
  </button>;
}
