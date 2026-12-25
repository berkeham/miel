'use client';
import { memo, useDeferredValue, useMemo, useState } from 'react';
import { Search, X } from 'lucide-react';
import { getState, useStore } from '@/lib/store';
import { fold, num, tl, uuid } from '@/lib/format';
import type { CartLine, OptionGroup, Product } from '@/lib/types';
import { unitOff } from './ItemDiscount';
import { Btn, cx, Modal, Stepper } from './kit';

const groupsOf = (p: Product) => getState().optionGroups.filter((g) => g.active && p.groups.includes(g.id) && g.options.some((o) => o.active));
export const lineTotal = (l: CartLine) => l.qty * Math.max(0, l.price + l.options.reduce((a, o) => a + o.price, 0));
export const linePrice = (l: CartLine) => Math.max(0, l.price + l.options.reduce((a, o) => a + o.price, 0));
export const lineDisc = (l: CartLine) => l.qty * unitOff(linePrice(l), l.disc);
export const cartTotal = (c: CartLine[]) => c.reduce((a, l) => a + lineTotal(l), 0);
const same = (a: CartLine, b: CartLine) => !a.disc && !b.disc && a.product_id === b.product_id && a.note === b.note && a.options.length === b.options.length && a.options.every((o) => b.options.some((x) => x.id === o.id));
export const addLine = (cart: CartLine[], l: CartLine) => { const i = cart.findIndex((x) => same(x, l)); return i < 0 ? [...cart, l] : cart.map((x, j) => (j === i ? { ...x, qty: Math.min(99, x.qty + l.qty) } : x)); };
const newLine = (p: Product): CartLine => ({ key: uuid(), product_id: p.id, name: p.name, qty: 1, price: p.price, options: [], note: '' });

/** Bir dokunuş = bir ürün. Yalnızca zorunlu seçeneği olan ürünler (ör. Türk kahvesi şekeri) seçim penceresi açar. */
export function Picker({ cart, setCart, head }: { cart: CartLine[]; setCart: (c: CartLine[]) => void; head?: React.ReactNode }) {
  const cats = useStore((s) => s.categories), products = useStore((s) => s.products), compact = useStore((s) => s.settings.density === 'compact');
  const live = useMemo(() => products.filter((p) => p.active), [products]);
  const tabs = useMemo(() => cats.filter((c) => c.active && (c.kind === 'new' ? live.some((p) => p.is_new) : c.kind === 'popular' ? live.some((p) => p.is_popular) : live.some((p) => p.category_id === c.id))), [cats, live]);
  const [cat, setCat] = useState<string | null>(null); const [s, setS] = useState(''); const ds = useDeferredValue(s); const [edit, setEdit] = useState<CartLine | null>(null);
  const cur = tabs.find((c) => c.id === cat) ?? tabs.find((c) => c.kind === 'popular') ?? tabs[0];
  const list = useMemo(() => {
    const words = fold(ds).split(/\s+/).filter(Boolean);
    if (words.length) return live.filter((p) => words.every((w) => p.search.split(' ').some((x) => x.startsWith(w)) || (w.length > 2 && p.search.includes(w)))).sort((a, b) => Number(b.search.startsWith(words[0])) - Number(a.search.startsWith(words[0])));
    if (!cur) return []; return live.filter((p) => (cur.kind === 'new' ? p.is_new : cur.kind === 'popular' ? p.is_popular : p.category_id === cur.id));
  }, [ds, live, cur]);
  const sections = useMemo(() => { const m = new Map<string, Product[]>(); for (const p of list) { const k = ds || cur?.kind !== 'normal' ? '' : p.subgroup ?? ''; m.set(k, [...(m.get(k) ?? []), p]); } return [...m]; }, [list, ds, cur]);
  const count = useMemo(() => { const m: Record<string, number> = {}; cart.forEach((l) => (m[l.product_id] = (m[l.product_id] ?? 0) + l.qty)); return m; }, [cart]);
  const tap = (p: Product) => { if (!p.in_stock) return; const l = newLine(p); if (groupsOf(p).some((g) => g.min_select > 0)) setEdit(l); else setCart(addLine(cart, l)); };
  return <div className="flex h-full min-h-0 flex-col">
    <div className="shrink-0 px-3 pt-3 md:px-4">{head}
      <div className="relative"><Search size={18} className="absolute top-1/2 left-3 -translate-y-1/2 text-mute" /><input aria-label="Ürün ara" placeholder="Ürün ara" enterKeyHint="search" className="field !min-h-12 !pr-11 !pl-10" value={s} onChange={(e) => setS(e.target.value)} onKeyDown={(e) => { if (e.key === 'Enter' && list.length) { tap(list[0]); setS(''); } }} />{s && <button aria-label="Aramayı temizle" className="absolute top-0 right-0 grid size-12 place-items-center text-mute" onClick={() => setS('')}><X size={18} /></button>}</div>
      {!s && <div className="noscroll -mx-3 mt-3 flex gap-1.5 overflow-x-auto px-3 md:mx-0 md:flex-wrap md:px-0" role="tablist" aria-label="Kategoriler">{tabs.map((c) => <button key={c.id} role="tab" aria-selected={c === cur} onClick={() => setCat(c.id)} className={cx('min-h-10 shrink-0 rounded-md px-3.5 transition-colors', c === cur ? 'bg-gold font-semibold text-[#17130b]' : 'bg-card text-ink hover:bg-hover')}>{c.name}</button>)}</div>}
    </div>
    <div className="scroll min-h-0 flex-1 px-3 pt-3 pb-6 md:px-4">
      {!list.length && <p className="py-12 text-center text-mute">{s ? `“${s}” bulunamadı.` : 'Bu kategoride ürün yok.'}</p>}
      {sections.map(([h, l]) => <section key={h} className="mb-4">{h && <h3 className="mb-2 text-sm font-medium text-mute">{h}</h3>}<div className={cx('grid grid-cols-2 gap-2', compact ? 'sm:grid-cols-[repeat(auto-fill,minmax(150px,1fr))]' : 'sm:grid-cols-[repeat(auto-fill,minmax(172px,1fr))]')}>{l.map((p) => <Tile key={p.id} p={p} n={count[p.id] ?? 0} tap={tap} />)}</div></section>)}
    </div>
    {edit && <LineEditor line={edit} onClose={() => setEdit(null)} onSave={(l) => { setCart(addLine(cart, l)); setEdit(null); }} label="Sepete ekle" />}
  </div>;
}
const Tile = memo(function Tile({ p, n, tap }: { p: Product; n: number; tap: (p: Product) => void }) {
  return <button disabled={!p.in_stock} onClick={() => tap(p)} className={cx('relative flex h-[78px] items-stretch overflow-hidden rounded-md text-left transition-[background,transform] active:scale-[.98] disabled:opacity-50', n ? 'bg-[#352b1a]' : 'bg-card hover:bg-hover')}>
    {p.image_url ? <img src={p.image_url} alt="" loading="lazy" decoding="async" className="h-full w-[58px] shrink-0 object-cover" /> : <span className="h-full w-[58px] shrink-0 bg-panel" />}
    <span className="flex min-w-0 flex-1 flex-col justify-between px-2.5 py-2"><span className="line-clamp-2 text-[14.5px] leading-[1.2] font-medium">{p.name}</span><span className="num text-gold2">{p.in_stock ? num(p.price) : 'Stokta yok'}</span></span>
    {n > 0 && <span className="num absolute top-0 left-0 grid h-7 min-w-7 place-items-center rounded-br-md bg-gold px-1.5 text-[#17130b]">{n}</span>}
  </button>;
});
export function LineEditor({ line, onClose, onSave, onRemove, label = 'Kaydet' }: { line: CartLine; onClose: () => void; onSave: (l: CartLine) => void; onRemove?: () => void; label?: string }) {
  const p = useStore((s) => s.products.find((x) => x.id === line.product_id)); const [l, setL] = useState(line); const groups: OptionGroup[] = p ? groupsOf(p) : [];
  const has = (id: string) => l.options.some((o) => o.id === id); const missing = groups.find((g) => g.options.filter((o) => has(o.id)).length < g.min_select);
  const pick = (g: OptionGroup, o: OptionGroup['options'][number]) => { const inG = l.options.filter((x) => g.options.some((y) => y.id === x.id)), rest = l.options.filter((x) => !g.options.some((y) => y.id === x.id)); const v = { id: o.id, name: o.name, price: o.price_delta };
    setL({ ...l, options: has(o.id) ? (inG.length <= g.min_select && g.max_select === 1 ? l.options : l.options.filter((x) => x.id !== o.id)) : [...rest, ...(g.max_select === 1 ? [] : inG.slice(-(g.max_select - 1))), v] }); };
  return <Modal title={l.name} onClose={onClose} foot={<>{onRemove && <Btn v="danger" onClick={onRemove} className="mr-auto">Çıkar</Btn>}<Btn v="primary" size="lg" className="flex-1" disabled={!!missing} onClick={() => onSave({ ...l, note: l.note.trim() })}>{missing ? `${missing.name} seçin` : `${label} · ${tl(lineTotal(l))}`}</Btn></>}>
    {p?.description && <p className="mb-4 text-mute">{p.description}{p.allergens && p.allergens !== 'Yok' ? ` Alerjen: ${p.allergens}.` : ''}</p>}
    <div className="mb-5 flex items-center justify-between"><span>Adet</span><Stepper value={l.qty} set={(qty) => setL({ ...l, qty })} /></div>
    {groups.map((g) => <fieldset key={g.id} className="mb-5"><legend className="mb-2 text-sm text-mute">{g.name}{g.min_select ? ' (zorunlu)' : ''}</legend><div className="flex flex-wrap gap-2">{g.options.filter((o) => o.active).map((o) => <button key={o.id} aria-pressed={has(o.id)} onClick={() => pick(g, o)} className={cx('min-h-11 rounded-md px-4', has(o.id) ? 'bg-gold font-semibold text-[#17130b]' : 'bg-panel hover:bg-hover')}>{o.name}{o.price_delta ? ` +${num(o.price_delta)}` : ''}</button>)}</div></fieldset>)}
    <label className="block"><span className="mb-1.5 block text-sm text-mute">Not</span><input className="field" maxLength={200} placeholder="Örneğin: sütü az olsun" value={l.note} onChange={(e) => setL({ ...l, note: e.target.value })} /></label>
  </Modal>;
}
export function CartList({ cart, setCart }: { cart: CartLine[]; setCart: (c: CartLine[]) => void }) {
  const [edit, setEdit] = useState<CartLine | null>(null); const put = (l: CartLine) => setCart(cart.map((x) => (x.key === l.key ? l : x)));
  return <><ul>{cart.map((l) => <li key={l.key} className="flex items-center gap-2 border-b border-[#2b2a28] py-2 last:border-0"><button className="min-w-0 flex-1 py-1 text-left" onClick={() => setEdit(l)}><span className="block truncate font-medium">{l.name}</span><span className="block truncate text-sm text-mute">{l.options.length || l.note ? [...l.options.map((o) => o.name), l.note].filter(Boolean).join(', ') : 'Seçenek veya not ekle'}</span></button>
    {l.disc && <button className="min-h-10 px-1 text-sm text-ok underline" aria-label={`${l.name} indirimini kaldır`} onClick={() => put({ ...l, disc: undefined })}>−{num(lineDisc(l))} kaldır</button>}<span className="num w-16 text-right">{num(lineTotal(l) - lineDisc(l))}</span><Stepper value={l.qty} min={0} set={(n) => (n ? put({ ...l, qty: n }) : setCart(cart.filter((x) => x.key !== l.key)))} /></li>)}</ul>
    {edit && <LineEditor line={edit} onClose={() => setEdit(null)} onSave={(l) => { put(l); setEdit(null); }} onRemove={() => { setCart(cart.filter((x) => x.key !== edit.key)); setEdit(null); }} />}</>;
}
