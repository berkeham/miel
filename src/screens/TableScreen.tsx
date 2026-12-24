'use client';
import { useState } from 'react';
import { ChevronLeft, CloudOff, Plus, Send, ShoppingBasket } from 'lucide-react';
import { fail, setDraft, submitOrder, toast, useCan, useStore } from '@/lib/store';
import { go } from '@/lib/nav';
import { time, tl } from '@/lib/format';
import type { CartLine } from '@/lib/types';
import { CartList, cartTotal, Picker } from '@/ui/Picker';
import { OrderActions, OrderLines, PaymentHistory, Totals } from '@/ui/Ticket';
import { Btn, cx, Tag } from '@/ui/kit';
const none: CartLine[] = [];
export default function TableScreen({ id }: { id: string }) {
  const table = useStore((s) => s.tables.find((t) => t.id === id)); const order = useStore((s) => Object.values(s.orders).find((o) => o.table_id === id && o.status === 'open')); const outbox = useStore((s) => s.outbox); const cart = useStore((s) => s.drafts[id] ?? none); const make = useCan('order.create');
  const pend = outbox.filter((p) => p.table_id === id); const [tab, setTab] = useState<'bill' | 'add'>(order || pend.length || !make ? 'bill' : 'add'); const [busy, setBusy] = useState(false); const setCart = (c: CartLine[]) => setDraft(id, c); const n = cart.reduce((a, l) => a + l.qty, 0);
  if (!table) return <div className="p-6"><p className="mb-4 text-mute">Bu masa bulunamadı.</p><Btn onClick={() => go('/masalar')}>Masalara dön</Btn></div>;
  const send = async () => {
    if (busy || !cart.length) return; setBusy(true); const items = cart; setDraft(id, []);
    try { const r = await submitOrder({ table_id: id, order_id: null, label: table.name }, items); if (r === 'sent') toast(`${table.name} siparişi gönderildi`); else toast('Sipariş cihaza kaydedildi', 'info', 'Bağlantı gelince otomatik gönderilecek.'); if (window.innerWidth < 768) go('/masalar'); setTab('bill'); }
    catch (e) { setDraft(id, items); fail(e); } finally { setBusy(false); }
  };
  const SendBtn = <Btn v="primary" size="lg" className="w-full" disabled={!n || busy} onClick={send}><Send size={19} />{busy ? 'Gönderiliyor…' : `Siparişi gönder · ${tl(cartTotal(cart))}`}</Btn>;
  return <div className="flex h-full flex-col md:flex-row">
    <header className="flex h-[58px] shrink-0 items-center gap-2 border-b border-[#262524] px-3 md:hidden"><button aria-label="Masalara dön" onClick={() => go('/masalar')} className="-ml-1 grid size-11 place-items-center"><ChevronLeft size={26} /></button><h1 className="num text-2xl">{table.name}</h1><span className="ml-auto text-right">{order && <><span className="num block text-lg leading-tight text-gold2">{tl(order.remaining)}</span><span className="block text-[13px] text-mute">{order.waiter} · {time(order.opened_at)}</span></>}</span></header>
    {make && <div className="grid shrink-0 grid-cols-2 border-b border-[#262524] md:hidden" role="tablist">{(['bill', 'add'] as const).map((k) => <button key={k} role="tab" aria-selected={tab === k} onClick={() => setTab(k)} className={cx('min-h-12 border-b-2', tab === k ? 'border-gold font-medium' : 'border-transparent text-mute')}>{k === 'bill' ? 'Hesap' : `Ürün ekle${n ? ` (${n})` : ''}`}</button>)}</div>}
    {make && <section className={cx('min-h-0 min-w-0 flex-1 md:block', tab === 'add' ? 'block' : 'hidden')}><Picker cart={cart} setCart={setCart} head={<div className="mb-3 hidden items-center gap-2 md:flex"><button aria-label="Masalara dön" onClick={() => go('/masalar')} className="-ml-2 grid size-10 place-items-center rounded-md text-mute hover:bg-card hover:text-ink"><ChevronLeft size={24} /></button><h1 className="num text-[28px] leading-none">{table.name}</h1><span className="text-mute">{order ? `${order.waiter} · ${time(order.opened_at)} açıldı` : 'Boş masa'}</span></div>} /></section>}
    <aside className={cx('min-h-0 flex-1 flex-col bg-bg2 md:flex md:w-[390px] md:flex-none', !make && 'md:mx-auto', tab === 'bill' ? 'flex' : 'hidden')}>
      <div className="scroll min-h-0 flex-1 px-3 pt-4 md:px-4">
        {cart.length > 0 && <section className="mb-4 rounded-md bg-card px-3 pt-3 pb-1"><h2 className="flex items-center gap-2 text-sm font-medium text-gold2"><ShoppingBasket size={16} />Gönderilmemiş sepet</h2><CartList cart={cart} setCart={setCart} /></section>}
        {pend.map((p) => <section key={p.id} className="mb-3 rounded-md border border-dashed border-[#6b4a23] p-3"><h3 className="mb-1 flex items-center gap-2 text-sm text-warn"><CloudOff size={15} />{time(p.at)} · {p.by} · gönderilmeyi bekliyor</h3>{p.items.map((i) => <p key={i.key}><span className="num text-gold">{i.qty}x</span> {i.name}</p>)}{p.error && <p className="mt-1 text-bad">{p.error}</p>}</section>)}
        {order ? <><OrderLines order={order} /><PaymentHistory order={order} /></> : !cart.length && !pend.length && <p className="px-2 py-14 text-center text-mute">{make ? 'Bu masada açık hesap yok. Ürün seçerek başlayın.' : 'Bu masada açık hesap yok.'}</p>}
      </div>
      <div className="shrink-0 border-t border-line px-4 pt-3 pb-[max(14px,env(safe-area-inset-bottom))]">
        {n > 0 ? <>{order && <p className="mb-2 flex justify-between text-mute"><span>Gönderilince toplam</span><span className="num text-ink">{tl(order.total + cartTotal(cart))}</span></p>}{SendBtn}</> : order ? <><Totals o={order} /><div className="mt-2"><OrderActions order={order} onClosed={() => go('/masalar')} /></div>{make && <Btn size="lg" className="mt-2 w-full md:hidden" onClick={() => setTab('add')}><Plus size={19} />Ürün ekle</Btn>}</> : <p className="hidden py-2 text-mute md:block">Toplam <span className="num float-right text-ink">0 TL</span></p>}
        {order?.bill && <div className="mt-2"><Tag c="warn">Müşteri hesap istedi</Tag></div>}
      </div>
    </aside>
    {tab === 'add' && n > 0 && <div className="flex shrink-0 gap-2 border-t border-line bg-bg2 p-3 pb-[max(12px,env(safe-area-inset-bottom))] md:hidden"><Btn size="lg" className="!px-4" title="Sepeti gör" onClick={() => setTab('bill')}><ShoppingBasket size={20} /><span className="num">{n}</span></Btn><div className="min-w-0 flex-1">{SendBtn}</div></div>}
  </div>;
}
