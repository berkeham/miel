'use client';
import { useState } from 'react';
import { num, parseTL, tl } from '@/lib/format';
import { getState } from '@/lib/store';
import { approved, Btn, cx, Modal, Stepper } from './kit';

export type Disc = { k: 'percent' | 'amount'; v: number; r: string };
/** Adet başı indirim; sunucudaki hesapla birebir aynı. */
export const unitOff = (price: number, d?: Pick<Disc, 'k' | 'v'> | null) => (d ? Math.min(price, d.k === 'percent' ? Math.round((price * d.v) / 100) : d.v) : 0);
export interface DiscRow { id: string; name: string; info: string; price: number; left: number; off: number }
/** Bir veya birkaç ürüne, seçilen adet kadar indirim. manual: hesaptaki mevcut elle indirimler, subtotal: indirimsiz tutar (onay sınırı için). */
export function ItemDiscountSheet({ rows, pick, manual, subtotal, onApply, onClose }: { rows: DiscRow[]; pick?: string; manual: number; subtotal: number; onApply: (sel: { id: string; qty: number }[], d: Disc, approval: string | null) => Promise<unknown>; onClose: () => void }) {
  const only = pick ? rows.filter((r) => r.id === pick) : rows;
  const [sel, setSel] = useState<Record<string, number>>(only.length === 1 ? { [only[0].id]: only[0].left } : {}); const [k, setK] = useState<Disc['k']>('percent'); const [v, setV] = useState(''); const [r, setR] = useState(''); const [busy, setBusy] = useState(false);
  const raw = parseTL(v), val = raw == null ? null : k === 'percent' ? raw / 100 : raw; const good = val != null && val > 0 && (k === 'amount' || val <= 100); const chosen = only.filter((x) => sel[x.id] > 0);
  const amount = good ? chosen.reduce((a, x) => a + sel[x.id] * unitOff(x.price, { k, v: val }), 0) : 0, max = getState().profile?.max_discount_pct ?? 0;
  const why = !chosen.length ? 'Ürün seçin' : !good ? (k === 'percent' && val != null && val > 100 ? 'En fazla %100' : 'İndirimi yazın') : r.trim().length < 3 ? 'Nedenini yazın' : '';
  const apply = async () => { if (why || busy) return; setBusy(true); try { const run = (a: string | null) => onApply(chosen.map((x) => ({ id: x.id, qty: sel[x.id] })), { k, v: val!, r: r.trim() }, a).then(() => true); const done = (manual + amount) * 100 > subtotal * max ? await approved('order.discount_unlimited', 'Bu indirim sınırınızı aşıyor,', run) : await run(null); if (done) onClose(); } finally { setBusy(false); } };
  return <Modal title="Ürüne indirim" onClose={() => !busy && onClose()} foot={<Btn v="primary" size="lg" className="flex-1" disabled={!!why || busy} onClick={apply}>{busy ? 'Kaydediliyor…' : why || `${tl(amount)} indirim yap`}</Btn>}>
    <ul className="rounded-md bg-card px-3">{only.map((x) => { const n = sel[x.id] ?? 0; return <li key={x.id} className="flex min-h-14 items-center gap-3 border-b border-line py-1.5 last:border-0"><label className="flex min-w-0 flex-1 items-center gap-3 py-2"><input type="checkbox" checked={n > 0} onChange={(e) => setSel({ ...sel, [x.id]: e.target.checked ? x.left : 0 })} /><span className="min-w-0"><span className="block truncate font-medium">{x.left > 1 && <span className="num text-gold">{x.left}x </span>}{x.name}</span><span className="block text-sm text-mute">{num(x.price)}{x.info && ` · ${x.info}`}{x.off > 0 && ` · şu an ${num(x.off)} indirimli`}</span></span></label>{x.left > 1 && n > 0 && <Stepper value={n} min={0} max={x.left} set={(q) => setSel({ ...sel, [x.id]: q })} />}</li>; })}</ul>
    <div className="mt-4 grid grid-cols-2 gap-1 rounded-md bg-bg p-1">{(['percent', 'amount'] as const).map((m) => <button key={m} type="button" aria-pressed={k === m} onClick={() => setK(m)} className={cx('min-h-11 rounded-sm', k === m ? 'bg-panel font-medium text-ink' : 'text-mute')}>{m === 'percent' ? 'Yüzde (%)' : 'Tutar (TL)'}</button>)}</div>
    <div className="mt-3 grid grid-cols-[130px_1fr] gap-3"><label className="block"><span className="mb-1.5 block text-sm text-mute">{k === 'percent' ? 'Yüzde kaç?' : 'Kaç TL?'}</span><input className="field num !text-lg" inputMode="decimal" aria-label="İndirim değeri" value={v} onChange={(e) => setV(e.target.value.replace(/[^0-9.,]/g, ''))} /></label><label className="block"><span className="mb-1.5 block text-sm text-mute">Neden</span><input className="field" aria-label="İndirim nedeni" maxLength={120} value={r} onChange={(e) => setR(e.target.value)} onKeyDown={(e) => { if (e.key === 'Enter') apply().catch(() => {}); }} /></label></div>
    {k === 'amount' && <p className="mt-2 text-sm text-mute">Yazdığınız tutar her bir adetten düşer.</p>}
  </Modal>;
}
