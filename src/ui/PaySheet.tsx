'use client';
import { useEffect, useMemo, useRef, useState } from 'react';
import { Banknote, CreditCard, Delete, UtensilsCrossed, X } from 'lucide-react';
import { fail, toast, useStore } from '@/lib/store';
import { num, parseTL, plain, tl, uuid } from '@/lib/format';
import { AppError } from '@/lib/supabase';
import type { Item, Method, PayLine } from '@/lib/types';
import { approved, Btn, confirm, cx, Modal, Stepper } from './kit';

interface OG { id: string; name: string; price: number; info: string; left: number; parts: { id: string; left: number }[] }
/** Aynı ürünler tek satır; seçilen adet, ilk girilen siparişten başlayarak dağıtılır. */
function openGroups(items: Item[]): OG[] {
  const m = new Map<string, OG>(); for (const i of items) { const left = i.qty - i.paid_qty; if (i.status === 'cancelled' || left <= 0) continue; const info = i.options.map((o) => o.name).join(', '), price = i.price - (i.disc ?? 0) / i.qty, k = `${i.product_id}|${price}|${info}`; const g = m.get(k) ?? { id: k, name: i.name, price, info, left: 0, parts: [] }; g.left += left; g.parts.push({ id: i.id, left }); m.set(k, g); } return [...m.values()];
}
const icon = { cash: Banknote, card: CreditCard, meal_card: UtensilsCrossed };
export interface PayArgs { txn: string; lines: PayLine[]; items: { item_id: string; qty: number }[] | null; overpay: number; approval: string | null }
/** subtotal: ürün indirimleri düşülmüş, hesap indirimi düşülmemiş tutar. Tek ödeme penceresi: tam, parçalı, karma yöntem ve ürün bazında ödeme. Tutarı son sözü söyleyen sunucu doğrular. */
export function PaySheet({ title, total, subtotal, paid, items, onPay, onClose }: { title: string; total: number; subtotal: number; paid: number; items?: Item[]; onPay: (a: PayArgs) => Promise<boolean>; onClose: () => void }) {
  const methods = useStore((s) => s.methods), brands = useStore((s) => s.brands); const remaining = total - paid; const open = useMemo(() => openGroups(items ?? []), [items]);
  const [mode, setMode] = useState<'amount' | 'items'>('amount'); const [sel, setSel] = useState<Record<string, number>>({}); const [lines, setLines] = useState<(PayLine & { k: string; over?: number })[]>([]); const [entry, setEntry] = useState(''); const [brandFor, setBrandFor] = useState<Method | null>(null); const [busy, setBusy] = useState(false);
  const [cash, setCash] = useState<{ id: string; amount: number } | null>(null); const [given, setGiven] = useState(''); const [people, setPeople] = useState(''); const [share, setShare] = useState(0); const [turn, setTurn] = useState(1);
  const txn = useRef(uuid()); const lock = useRef(false);
  const selQty = Object.values(sel).reduce((a, b) => a + b, 0), openQty = open.reduce((a, i) => a + i.left, 0), gross = open.reduce((a, i) => a + i.price * (sel[i.id] ?? 0), 0);
  const itemsDue = selQty && selQty === openQty ? remaining : Math.min(remaining, Math.round((gross * total) / (subtotal || 1)));
  const target = mode === 'items' ? itemsDue : remaining, sum = lines.reduce((a, l) => a + l.amount - (l.over ?? 0), 0), rest = target - sum, val = entry ? parseTL(entry) : rest;
  const seen = useRef({ mode, target }), paidNow = useRef(false);
  useEffect(() => {
    const was = seen.current; if (was.mode === mode && was.target === target) return; seen.current = { mode, target }; setLines([]); setCash(null);
    // Ödeme alırken masaya sipariş düştüyse ya da başka kasada ödeme alındıysa: yazılan tutar korunur, kasiyer uyarılır
    if (mode === 'amount' && was.mode === mode && !paidNow.current) { toast('Hesap değişti', 'info', `Yeni kalan ${tl(target)}. Tutarı kontrol edin.`); return; }
    paidNow.current = false; setEntry(mode === 'amount' && share && remaining > 0 ? plain(Math.min(share, remaining)) : '');
  /* eslint-disable-next-line react-hooks/exhaustive-deps */ }, [mode, target]);
  const split = (x: string) => { const t = x.replace(/\D/g, '').slice(0, 2), n = Number(t), v = n >= 2 ? Math.min(remaining, Math.ceil(remaining / n / 100) * 100) : 0; setPeople(t); setShare(v); setTurn(1); setEntry(v ? plain(v) : ''); };
  const push = (l: PayLine & { k: string; over?: number }) => { setLines((x) => [...x, l]); setCash(null); const left = rest - (l.amount - (l.over ?? 0)); setEntry(share && mode === 'amount' && left > 0 ? plain(Math.min(share, left)) : ''); };
  const add = async (m: Method, brand?: string | null) => {
    if (m.kind === 'meal_card' && brand === undefined && brands.some((b) => b.active)) return setBrandFor(m); setBrandFor(null);
    if (val == null || val <= 0 || rest <= 0) return; const amount = Math.min(val, rest), extra = val - amount; const l: PayLine & { k: string; over?: number } = { k: uuid(), method: m.id, brand: brand ?? null, amount };
    if (m.kind === 'cash') { setCash({ id: m.id, amount }); setGiven(extra ? plain(val) : ''); return; }
    if (extra) { if (mode === 'items' || sum + rest !== remaining) return fail(new Error(`En fazla ${tl(rest)} alınabilir.`)); const ok = await confirm('Hesaptan fazla tutar', <p>Hesap {tl(rest)}, girilen {tl(val)}. Aradaki <b>{tl(extra)}</b> satışa eklenmez; yönetici onayıyla “fazla tahsilat” geliri olarak kaydedilir.</p>, 'Fazla tahsilat olarak ekle', async () => {}, false); if (!ok) return; l.amount = val; l.over = extra; }
    push(l);
  };
  const key = (k: string) => (cash ? setGiven : setEntry)((e) => (k === 'del' ? e.slice(0, -1) : k === ',' ? (e.includes(',') ? e : (e || '0') + ',') : e.includes(',') && e.split(',')[1].length >= 2 ? e : e === '0' ? k : e + k));
  const pay = async (list = lines) => {
    if (lock.current) return; lock.current = true; setBusy(true); const overpay = list.reduce((a, l) => a + (l.over ?? 0), 0);
    paidNow.current = true; const run = (approval: string | null) => onPay({ txn: txn.current, lines: list.map(({ k: _k, over: _o, ...l }) => l), items: mode === 'items' ? open.flatMap((g) => { let n = sel[g.id] ?? 0; return g.parts.flatMap((p) => { const q = Math.min(n, p.left); n -= q; return q ? [{ item_id: p.id, qty: q }] : []; }); }) : null, overpay, approval });
    try { const done = overpay ? await approved('payment.overpay', 'Fazla ödeme almak', run) : await run(null); const back = list.reduce((a, l) => a + (l.tendered ? l.tendered - l.amount : 0), 0); if (done !== undefined && back > 0) toast(`Para üstü: ${tl(back)}`, 'info'); if (done === true) return onClose(); if (done === false) { txn.current = uuid(); setLines([]); setCash(null); setSel({}); setTurn((t) => t + 1); } }
    catch (e) { paidNow.current = false; if (e instanceof AppError && e.network) fail(new Error('Yanıt alınamadı. Aynı düğmeye yeniden basın; ödeme iki kez kaydedilmez.')); else { txn.current = uuid(); fail(e); } }
    finally { lock.current = false; setBusy(false); }
  };
  const change = lines.reduce((a, l) => a + (l.tendered ? l.tendered - l.amount : 0), 0); const ready = lines.length > 0 && (mode === 'amount' || rest === 0);
  const act = methods.filter((m) => m.active);
  const got = given ? parseTL(given) : null, back = cash && got != null ? got - cash.amount : null; const notes = cash ? [...new Set([5000, 10000, 20000, 50000, 100000].map((x) => Math.ceil(cash.amount / x) * x))].filter((x) => x > cash.amount).slice(0, 4) : [];
  const cashLine = () => ({ k: uuid(), method: cash!.id, brand: null, amount: cash!.amount, tendered: got ?? cash!.amount }); const cashDone = !!cash && rest - cash.amount === 0, closes = cashDone && target === remaining; const payCash = () => { if (back != null && back >= 0) return pay([...lines, cashLine()]); };
  return <Modal title={title} wide="xl" onClose={() => !busy && onClose()}>
    <div className="grid gap-5 md:grid-cols-[minmax(0,1fr)_380px]">
      <div className="min-w-0">
        <dl className="mb-4 grid grid-cols-3 gap-px overflow-hidden rounded-md bg-line text-center"><div className="bg-card py-2.5"><dt className="text-sm text-mute">Toplam hesap</dt><dd className="num text-xl">{tl(total)}</dd></div><div className="bg-card py-2.5"><dt className="text-sm text-mute">Önceden ödenen</dt><dd className="num text-xl text-ok">{tl(paid)}</dd></div><div className="bg-[#352b1a] py-2.5"><dt className="text-sm text-gold2">Kalan</dt><dd className="num text-xl text-gold2" data-testid="remaining">{tl(remaining - sum)}</dd></div></dl>
        {items && <div className="mb-3 grid grid-cols-2 gap-1 rounded-md bg-bg p-1">{(['amount', 'items'] as const).map((m) => <button key={m} aria-pressed={mode === m} onClick={() => setMode(m)} className={cx('min-h-10 rounded-sm', mode === m ? 'bg-panel font-medium text-ink' : 'text-mute')}>{m === 'amount' ? 'Tutara göre' : 'Ürün seçerek'}</button>)}</div>}
        {mode === 'items' ? <div><ul className="rounded-md bg-card px-3">{open.map((i) => { const left = i.left, n = sel[i.id] ?? 0; return <li key={i.id} className="flex min-h-14 items-center gap-3 border-b border-line py-1.5 last:border-0"><label className="flex min-w-0 flex-1 items-center gap-3 py-2"><input type="checkbox" checked={n > 0} onChange={(e) => setSel({ ...sel, [i.id]: e.target.checked ? left : 0 })} /><span className="min-w-0"><span className="block truncate font-medium">{i.name}</span><span className="block text-sm text-mute">{left} adet ödenmedi · {num(i.price)}{i.info && ` · ${i.info}`}</span></span></label>{left > 1 && <Stepper value={n} min={0} max={left} set={(q) => setSel({ ...sel, [i.id]: q })} />}<span className="num w-16 text-right">{num(i.price * n)}</span></li>; })}</ul>{total !== subtotal && selQty > 0 && <p className="mt-2 text-sm text-mute">İndirim, seçilen ürünlere oranında yansıtıldı.</p>}{!selQty && <p className="mt-3 text-mute">Müşterinin ödeyeceği ürünleri işaretleyin.</p>}</div>
          : <div className="mb-3 flex flex-wrap items-center gap-3 rounded-md bg-card px-4 py-3"><label className="flex items-center gap-3">Kişiye böl<input className="field num !w-20 text-center !text-lg" inputMode="numeric" aria-label="Kişi sayısı" placeholder="Kaç?" value={people} onChange={(e) => split(e.target.value)} /></label>{share > 0 && <><span>Kişi başı <span className="num text-xl text-gold2">{tl(share)}</span></span><span className="ml-auto text-sm text-mute">{Math.min(turn, Number(people))}. kişi ödüyor</span></>}</div>}
        {lines.length > 0 && <ul className="mt-3 rounded-md bg-card px-3" aria-label="Alınacak ödemeler">{lines.map((l) => <li key={l.k} className="flex min-h-12 items-center gap-3 border-b border-line last:border-0"><span className="min-w-0 flex-1 truncate">{methods.find((m) => m.id === l.method)?.name}{l.brand ? ` · ${brands.find((b) => b.id === l.brand)?.name}` : ''}{l.tendered ? <span className="text-sm text-mute"> · {num(l.tendered)} verildi</span> : ''}{l.over ? <span className="text-sm text-warn"> · {num(l.over)} fazla</span> : ''}</span><span className="num text-lg">{tl(l.amount)}</span><button aria-label="Ödeme satırını kaldır" className="grid size-10 place-items-center text-mute hover:text-ink" onClick={() => setLines(lines.filter((x) => x.k !== l.k))}><X size={17} /></button></li>)}</ul>}
        {change > 0 && <p className="mt-3 flex items-baseline justify-between rounded-md bg-[#1b3325] px-4 py-3"><span>Para üstü</span><span className="num text-2xl text-[#a9e4bd]">{tl(change)}</span></p>}
      </div>
      {cash ? <div>
        <div className="flex items-baseline justify-between"><span className="text-mute">Alınacak nakit</span><span className="num text-2xl">{tl(cash.amount)}</span></div>
        <label className="mt-3 block"><span className="font-medium text-gold2">Müşteri kaç TL verdi?</span><input key="given" autoFocus data-kb="pad" aria-label="Müşterinin verdiği" inputMode="decimal" className="num w-full border-b-2 border-gold bg-transparent py-1 text-right !text-[38px] leading-tight !outline-none placeholder:text-[#5a564f]" placeholder="0" value={given} onChange={(e) => setGiven(e.target.value.replace(/[^0-9.,]/g, ''))} onKeyDown={(e) => { if (e.key === 'Enter' && back != null && back >= 0) payCash(); }} /></label>
        <div className="mt-2 flex flex-wrap gap-2"><Btn size="sm" className="flex-1" onClick={() => setGiven(plain(cash.amount))}>Tam verdi</Btn>{notes.map((n) => <Btn key={n} size="sm" className="flex-1" onClick={() => setGiven(plain(n))}>{num(n)}</Btn>)}</div>
        <div className="mt-3 hidden grid-cols-3 gap-1.5 md:grid">{['7', '8', '9', '4', '5', '6', '1', '2', '3', ',', '0', 'del'].map((k) => <button key={k} aria-label={k === 'del' ? 'Sil' : k} onClick={() => key(k)} className="num grid h-12 place-items-center rounded-md bg-card text-xl hover:bg-hover active:bg-panel">{k === 'del' ? <Delete size={20} /> : k}</button>)}</div>
        <p aria-live="polite" className={cx('mt-3 flex items-baseline justify-between rounded-md px-4 py-3', back == null ? 'bg-card text-mute' : back < 0 ? 'bg-[#3a1d1a] text-[#ffb3a8]' : 'bg-[#1b3325] text-[#a9e4bd]')}><span className="text-lg">{back != null && back < 0 ? 'Eksik' : 'Para üstü'}</span><span className="num text-[34px] leading-none" data-testid="change">{back == null ? '–' : tl(Math.abs(back))}</span></p>
        <Btn v="primary" size="lg" className="mt-3 w-full" disabled={back == null || back < 0 || busy || (mode === 'items' && !cashDone)} onClick={payCash}>{busy ? 'Kaydediliyor…' : closes ? 'Hesabı kapat' : `${tl(sum + cash.amount)} ödemeyi al`}</Btn>
        <div className="mt-2 flex gap-2"><Btn v="ghost" className="flex-1" disabled={busy} onClick={() => setCash(null)}>Geri</Btn>{!cashDone && <Btn className="flex-1" disabled={back == null || back < 0 || busy} onClick={() => push(cashLine())}>Kalanı başka yöntemle al</Btn>}</div>
      </div> : <div>
        <label className="block"><span className="text-sm text-mute">Bu işlemde alınacak tutar</span><input data-auto data-kb="pad" aria-label="Alınacak tutar" inputMode="decimal" className="num w-full border-b-2 border-gold bg-transparent py-1 text-right !text-[38px] leading-tight !outline-none placeholder:text-ink" placeholder={plain(Math.max(0, rest))} value={entry} onChange={(e) => setEntry(e.target.value.replace(/[^0-9.,]/g, ''))} onKeyDown={(e) => { if (e.key === 'Enter' && ready) pay(); }} /></label>
        <div className="mt-3 hidden grid-cols-3 gap-1.5 md:grid">{['7', '8', '9', '4', '5', '6', '1', '2', '3', ',', '0', 'del'].map((k) => <button key={k} aria-label={k === 'del' ? 'Sil' : k} onClick={() => key(k)} className="num grid h-12 place-items-center rounded-md bg-card text-xl hover:bg-hover active:bg-panel">{k === 'del' ? <Delete size={20} /> : k}</button>)}</div>
        {brandFor ? <div className="mt-3"><p className="mb-2 text-sm text-mute">Yemek kartı markası</p><div className="grid grid-cols-2 gap-2">{brands.filter((b) => b.active).map((b) => <Btn key={b.id} onClick={() => add(brandFor, b.id)}>{b.name}</Btn>)}<Btn v="ghost" onClick={() => add(brandFor, null)}>Diğer</Btn></div></div>
          : <div className="mt-3 grid grid-cols-3 gap-2">{act.map((m) => { const I = icon[m.kind]; return <button key={m.id} disabled={rest <= 0 || !val || busy} onClick={() => add(m).catch(fail)} className="flex min-h-[68px] flex-col items-center justify-center gap-1 rounded-md bg-panel px-1 text-center text-sm leading-tight font-medium hover:bg-hover disabled:opacity-40"><I size={21} className="text-gold" />{m.kind === 'card' ? 'Kart' : m.name}</button>; })}</div>}
        <Btn v="primary" size="lg" className="mt-3 w-full" disabled={!ready || busy} onClick={() => pay()}>{busy ? 'Kaydediliyor…' : ready ? `${tl(sum)} ${rest === 0 && mode === 'amount' ? 'al ve hesabı kapat' : 'ödemeyi al'}` : rest > 0 && lines.length ? `${tl(rest)} daha ekleyin` : 'Ödeme yöntemi seçin'}</Btn>
      </div>}
    </div></Modal>;
}
