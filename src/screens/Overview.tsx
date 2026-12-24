'use client';
import { rpc } from '@/lib/supabase';
import { can, useStore } from '@/lib/store';
import { day, dayLong, num, qty, time, tl } from '@/lib/format';
import { Btn, Empty, ErrorNote, Loading, Page, useQuery } from '@/ui/kit';
import { go } from '@/lib/nav';
import { SalesBars } from '@/ui/Charts';
import { actionName, type Fin } from '@/lib/labels';
interface D extends Fin { day: string; open_count: number; open_total: number; pending_items: number; batches: number; top_product: { name: string; qty: number } | null; top_category: { name: string; amount: number } | null; hours: { key: string; sales: number; orders: number }[]; recent: { id: number; at: string; by: string; action: string; label: string }[]; low_stock: { name: string; qty: number; unit: string }[] }
export default function Overview() {
  const { data: d, error, reload } = useQuery(() => rpc<D>('dashboard'), [], ['order', 'finance', 'register', 'stock']); const reg = useStore((x) => x.register);
  if (!d) return <Page title="Genel Bakış"><ErrorNote error={error} retry={reload} />{!error && <Loading />}</Page>;
  const first = d.hours.findIndex((h) => h.sales), last = d.hours.findLastIndex((h) => h.sales); const hours = first < 0 ? [] : d.hours.slice(Math.min(first, 5), Math.max(last + 1, 16));
  return <Page title="Bugün" sub={dayLong(d.day)} actions={reg && !reg.open && can('register.manage') ? <Btn v="primary" onClick={() => go('/kasa')}>Kasayı aç</Btn> : undefined}>
    <div className="mb-5 grid gap-px overflow-hidden rounded-md bg-line lg:grid-cols-[1.25fr_2fr]">
      <div className="bg-bg2 p-5"><p className="text-mute">Ciro</p><p className="num text-[46px] leading-tight text-gold2">{tl(d.net_sales)}</p><p className="mt-1 text-mute">{d.orders} kapanan hesap, ortalama {tl(d.avg_order)}</p>{d.refunds > 0 && <p className="text-bad">{tl(d.refunds)} iade düşüldü</p>}</div>
      <dl className="grid grid-cols-2 gap-px bg-line sm:grid-cols-4">{([['Nakit', tl(d.cash)], ['Kart', tl(d.card)], ['Yemek kartı', tl(d.meal)], ['Toplam gider', tl(d.expenses)], ['Açık masa', d.open_count], ['Açık masa tutarı', tl(d.open_total)], ['Sipariş', d.batches], ['Açık masalarla toplam', tl(d.collected + d.open_total)]] as [string, React.ReactNode][]).map(([l, v]) => <div key={l} className="bg-bg2 px-4 py-3.5"><dt className="text-sm text-mute">{l}</dt><dd className="num text-xl">{v}</dd></div>)}</dl></div>
    <div className="grid gap-6 lg:grid-cols-[2fr_1fr]">
      <section><h2 className="mb-3 font-medium">Saatlere göre sipariş tutarı</h2>{hours.length ? <SalesBars data={hours} height={250} /> : <Empty>Bugün henüz sipariş yok.</Empty>}
        <div className="mt-6 grid gap-px overflow-hidden rounded-md bg-line sm:grid-cols-2"><div className="bg-bg2 px-4 py-3.5"><p className="text-sm text-mute">En çok satan ürün</p><p className="font-medium">{d.top_product ? `${d.top_product.name} (${d.top_product.qty} adet)` : '–'}</p></div><div className="bg-bg2 px-4 py-3.5"><p className="text-sm text-mute">En çok satış yapılan kategori</p><p className="font-medium">{d.top_category ? `${d.top_category.name} (${tl(d.top_category.amount)})` : '–'}</p></div></div>
        {can('stock.view') && d.low_stock.length > 0 && <div className="mt-5 rounded-md bg-[#3d2713] px-4 py-3"><p className="font-medium text-[#ffc795]">Azalan stoklar</p><p>{d.low_stock.map((x) => `${x.name} (${qty(x.qty)} ${x.unit})`).join(', ')}</p></div>}</section>
      <section><h2 className="mb-3 font-medium">Son işlemler</h2><ul>{d.recent.map((r) => <li key={r.id} className="flex gap-3 border-b border-[#262524] py-2"><span className="num w-11 shrink-0 text-mute">{time(r.at)}</span><span className="min-w-0"><span className="block truncate">{r.label ? `${r.label} · ` : ''}{actionName(r.action)}</span><span className="text-sm text-mute">{r.by}</span></span></li>)}</ul></section></div></Page>;
}
