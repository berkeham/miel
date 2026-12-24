'use client';
import { useCallback, useEffect, useRef, useState, type ReactNode } from 'react';
import { X, Search, Download, Printer, Check, AlertTriangle, Info, Minus, Plus } from 'lucide-react';
import { fold, parseNum, parseTL, plain } from '@/lib/format';
import { rpc, upload } from '@/lib/supabase';
import { can, fail, toast, useStore } from '@/lib/store';
import { exportExcel, type Sheet } from '@/lib/excel';

export const cx = (...a: (string | false | null | undefined)[]) => a.filter(Boolean).join(' ');
type V = 'primary' | 'plain' | 'ghost' | 'danger' | 'ok';
const look: Record<V, string> = {
  primary: 'bg-gold text-[#17130b] font-semibold hover:bg-gold2', plain: 'bg-panel text-ink hover:bg-hover border border-line', ghost: 'text-mute hover:text-ink hover:bg-panel',
  danger: 'bg-[#3a1d1a] text-[#ffb3a8] hover:bg-[#4a2420] border border-[#5d2d27]', ok: 'bg-[#1d3a28] text-[#a9e4bd] hover:bg-[#254a33] border border-[#2f5a40]',
};
/** Tıklama işlemi bitene kadar kendini kilitler: çift dokunuş ikinci işlem üretmez. */
export function Btn({ v = 'plain', size = 'md', className, onClick, children, disabled, title, type = 'button', form }: { v?: V; size?: 'sm' | 'md' | 'lg'; className?: string; onClick?: () => unknown; children: ReactNode; disabled?: boolean; title?: string; type?: 'button' | 'submit'; form?: string }) {
  const [busy, setBusy] = useState(false); const lock = useRef(false); const alive = useRef(true); useEffect(() => { alive.current = true; return () => { alive.current = false; }; }, []);
  const go = async () => { if (lock.current || !onClick) return; const r = onClick(); if (!(r instanceof Promise)) return; lock.current = true; setBusy(true); try { await r; } catch (e) { fail(e); } finally { lock.current = false; if (alive.current) setBusy(false); } };
  return <button type={type} form={form} title={title} aria-label={title} aria-busy={busy} disabled={disabled || busy} onClick={go}
    className={cx('inline-flex items-center justify-center gap-2 rounded-md whitespace-nowrap transition-colors disabled:opacity-45 select-none', size === 'sm' ? 'min-h-9 px-3 text-sm' : size === 'lg' ? 'min-h-13 px-5 text-[17px]' : 'min-h-11 px-4', look[v], className)}>{children}</button>;
}
export function Modal({ title, onClose, children, wide, foot }: { title: ReactNode; onClose: () => void; children: ReactNode; wide?: boolean | 'xl'; foot?: ReactNode }) {
  const ref = useRef<HTMLDivElement>(null); const close = useRef(onClose); close.current = onClose;
  useEffect(() => {
    const prev = document.activeElement as HTMLElement | null; const el = ref.current!; (el.querySelector<HTMLElement>('[data-auto]') ?? el).focus();
    const k = (e: KeyboardEvent) => {
      if (![...document.querySelectorAll('[role=dialog]')].at(-1)?.isSameNode(el)) return;
      if (e.key === 'Escape') { e.stopPropagation(); close.current(); }
      if (e.key === 'Tab') { const f = [...el.querySelectorAll<HTMLElement>('button:not(:disabled),input,select,textarea,a[href]')]; if (!f.length) return; const a = document.activeElement; if (e.shiftKey && a === f[0]) { e.preventDefault(); f.at(-1)!.focus(); } else if (!e.shiftKey && a === f.at(-1)) { e.preventDefault(); f[0].focus(); } }
    };
    window.addEventListener('keydown', k); return () => { window.removeEventListener('keydown', k); prev?.focus?.(); };
  }, []);
  return <div className="fixed inset-0 z-50 flex items-end justify-center bg-black/70 sm:items-center sm:p-5" onPointerDown={(e) => { if (e.target === e.currentTarget) onClose(); }}>
    <div ref={ref} role="dialog" aria-modal="true" tabIndex={-1} className={cx('pop flex max-h-[94dvh] w-full flex-col rounded-t-lg bg-bg2 outline-none sm:rounded-lg', wide === 'xl' ? 'sm:max-w-5xl' : wide ? 'sm:max-w-2xl' : 'sm:max-w-md')}>
      <div className="flex items-center gap-3 px-5 pt-4 pb-3"><h2 className="min-w-0 flex-1 text-lg font-semibold">{title}</h2><button onClick={onClose} aria-label="Kapat" className="-mr-2 grid size-11 place-items-center rounded-md text-mute hover:bg-panel hover:text-ink"><X size={20} /></button></div>
      <div className="scroll min-h-0 flex-1 px-5 pb-5">{children}</div>
      {foot && <div className="flex justify-end gap-2 border-t border-line px-5 py-3 pb-[max(12px,env(safe-area-inset-bottom))]">{foot}</div>}
    </div></div>;
}

/* ── Form penceresi ── */
export type Option = { value: string; label: string };
export interface FieldDef { key: string; label: string; type?: 'text' | 'money' | 'number' | 'int' | 'select' | 'date' | 'time' | 'datetime' | 'textarea' | 'check' | 'multi' | 'password' | 'tel' | 'email' | 'image' | 'document' | 'color'; options?: Option[]; required?: boolean; hint?: string; half?: boolean; when?: (v: Values) => boolean; auto?: boolean; suffix?: string; negative?: boolean }
// eslint-disable-next-line @typescript-eslint/no-explicit-any
export type Values = Record<string, any>;
interface FormReq { title: string; intro?: ReactNode; fields: FieldDef[]; initial?: Values; submit: string; danger?: boolean; wide?: boolean; run: (v: Values) => Promise<unknown> }
let openForm: ((r: FormReq & { done: (ok: boolean) => void }) => void) | null = null;
export const form = (r: FormReq) => new Promise<boolean>((done) => openForm?.({ ...r, done }));
export const confirm = (title: string, intro: ReactNode, submit: string, run: () => Promise<unknown>, danger = true) => form({ title, intro, submit, danger, fields: [], run });
export const reason = (title: string, submit: string, run: (r: string) => Promise<unknown>, intro?: ReactNode) => form({ title, intro, submit, danger: true, fields: [{ key: 'r', label: 'Neden', type: 'textarea', required: true, auto: true }], run: (v) => run(v.r) });

/** Yetki yoksa yönetici PIN'i ister; onay tek kullanımlıktır ve işlem geçmişine yazılır. */
export async function approved<T>(perm: string, what: string, run: (approval: string | null) => Promise<T>): Promise<T | undefined> {
  if (can(perm)) return run(null); let out: T | undefined;
  await form({ title: 'Yönetici onayı', intro: <p className="text-mute">{what} için yetkili bir kişinin 6 haneli PIN’i gerekiyor.</p>, submit: 'Onayla', fields: [{ key: 'pin', label: 'PIN', type: 'password', required: true, auto: true }],
    run: async (v) => { const r = await rpc<{ ok: boolean; approval: string; message: string }>('request_approval', { p_perm: perm, p_pin: v.pin }); if (!r.ok) throw new Error(r.message); out = await run(r.approval); } });
  return out;
}
export function FormHost() {
  const [stack, setStack] = useState<(FormReq & { done: (ok: boolean) => void; id: number })[]>([]);
  useEffect(() => { let n = 0; openForm = (r) => setStack((s) => [...s, { ...r, id: ++n }]); return () => { openForm = null; }; }, []);
  return <>{stack.map((r) => <FormModal key={r.id} r={r} close={(ok) => { setStack((s) => s.filter((x) => x.id !== r.id)); r.done(ok); }} />)}</>;
}
function FormModal({ r, close }: { r: FormReq & { id: number }; close: (ok: boolean) => void }) {
  const [v, setV] = useState<Values>(() => { const o: Values = { ...r.initial }; r.fields.forEach((f) => { const x = o[f.key]; if (f.type === 'money') o[f.key] = x == null || x === '' ? '' : plain(x); else if (f.type === 'number' || f.type === 'int') o[f.key] = x == null ? '' : String(x).replace('.', ','); else if (f.type === 'multi') o[f.key] = x ?? []; else if (f.type === 'check') o[f.key] = !!x; else if (f.type === 'select') o[f.key] = x ?? (f.required ? f.options?.[0]?.value : '') ?? ''; else o[f.key] = x ?? ''; }); return o; });
  const [err, setErr] = useState(''); const [busy, setBusy] = useState(false); const lock = useRef(false); const set = (k: string, x: unknown) => setV((s) => ({ ...s, [k]: x }));
  const submit = async (e?: React.FormEvent) => {
    e?.preventDefault(); if (lock.current) return; const out: Values = { ...v };
    for (const f of r.fields) {
      if (f.when && !f.when(v)) continue; const x = v[f.key];
      if (f.required && f.type !== 'check' && (x === '' || x == null || (Array.isArray(x) && !x.length))) return setErr(`${f.label} zorunlu.`);
      if (f.type === 'money' || f.type === 'number' || f.type === 'int') { if (x === '') { out[f.key] = null; continue; } const n = f.type === 'money' ? parseTL(x) : parseNum(x); if (n == null || (!f.negative && n < 0) || (f.type === 'int' && !Number.isInteger(n))) return setErr(`${f.label} için geçerli bir sayı girin.`); out[f.key] = n; }
      else if (typeof x === 'string') out[f.key] = f.type === 'password' ? x : x.trim();
    }
    lock.current = true; setBusy(true); setErr('');
    try { for (const f of r.fields) if ((f.type === 'image' || f.type === 'document') && out[f.key] instanceof File) out[f.key] = await upload(f.type === 'image' ? 'media' : 'documents', out[f.key]); await r.run(out); close(true); }
    catch (x) { setErr(x instanceof Error ? x.message : 'Hata'); setBusy(false); lock.current = false; }
  };
  const id = `f${r.id}`;
  return <Modal title={r.title} wide={r.wide} onClose={() => !busy && close(false)} foot={<><Btn v="ghost" onClick={() => close(false)} disabled={busy}>Vazgeç</Btn><Btn v={r.danger ? 'danger' : 'primary'} type="submit" form={id} disabled={busy}>{busy ? 'İşleniyor…' : r.submit}</Btn></>}>
    <form id={id} onSubmit={submit} className="grid grid-cols-2 gap-x-4 gap-y-4" autoComplete="off">
      {r.intro && <div className="col-span-2">{r.intro}</div>}
      {r.fields.map((f) => (f.when && !f.when(v) ? null : <Field key={f.key} f={f} value={v[f.key]} set={(x) => set(f.key, x)} id={`${id}-${f.key}`} />))}
      {err && <p role="alert" className="col-span-2 rounded-md bg-[#3a1d1a] px-3 py-2 text-[#ffb3a8]">{err}</p>}
    </form></Modal>;
}
function Field({ f, value, set, id }: { f: FieldDef; value: Values[string]; set: (v: unknown) => void; id: string }) {
  const auto = f.auto ? { 'data-auto': true } : {}; const lab = <span className="mb-1.5 block text-sm text-mute">{f.label}{!f.required && f.type !== 'check' && f.type !== 'multi' ? ' (isteğe bağlı)' : ''}</span>; const hint = f.hint && <span className="mt-1 block text-sm text-mute">{f.hint}</span>;
  if (f.type === 'check') return <label className="col-span-2 flex items-start gap-3 py-1"><input type="checkbox" className="mt-0.5" checked={value} onChange={(e) => set(e.target.checked)} /><span>{f.label}{hint}</span></label>;
  if (f.type === 'multi') return <fieldset className="col-span-2"><legend className="mb-1.5 text-sm text-mute">{f.label}</legend><MultiPick options={f.options ?? []} value={value} set={set} />{hint}</fieldset>;
  return <label className={cx('block', f.half ? 'col-span-2 sm:col-span-1' : 'col-span-2')} htmlFor={id}>{lab}
    {f.type === 'select' ? <select id={id} {...auto} className="field" value={value} onChange={(e) => set(e.target.value)}>{!f.required && <option value="">–</option>}{f.options?.map((o) => <option key={o.value} value={o.value}>{o.label}</option>)}</select>
      : f.type === 'textarea' ? <textarea id={id} {...auto} rows={2} className="field" value={value} onChange={(e) => set(e.target.value)} />
      : f.type === 'image' || f.type === 'document' ? <span className="flex items-center gap-3">{f.type === 'image' && (value instanceof File || value) ? <img src={value instanceof File ? URL.createObjectURL(value) : value} alt="" className="size-14 rounded-md bg-panel object-contain" /> : null}<input id={id} type="file" accept={f.type === 'image' ? 'image/png,image/jpeg,image/webp' : 'image/*,application/pdf'} className="field text-sm" onChange={(e) => e.target.files?.[0] && set(e.target.files[0])} /></span>
      : <span className="relative block"><input id={id} {...auto} className={cx('field', (f.type === 'money' || f.type === 'number' || f.type === 'int') && 'num text-lg')} type={f.type === 'password' ? 'password' : f.type === 'date' ? 'date' : f.type === 'time' ? 'time' : f.type === 'datetime' ? 'datetime-local' : f.type === 'tel' ? 'tel' : f.type === 'color' ? 'color' : 'text'} inputMode={f.type === 'money' || f.type === 'number' ? 'decimal' : f.type === 'int' ? 'numeric' : undefined} autoComplete={f.type === 'password' ? 'new-password' : 'off'} value={value} onChange={(e) => set(e.target.value)} />{(f.type === 'money' || f.suffix) && <span className="pointer-events-none absolute top-1/2 right-3 -translate-y-1/2 text-sm text-mute">{f.suffix ?? 'TL'}</span>}</span>}{hint}</label>;
}
function MultiPick({ options, value, set }: { options: Option[]; value: string[]; set: (v: string[]) => void }) {
  const [s, setS] = useState(''); const list = options.filter((o) => fold(o.label).includes(fold(s)));
  return <div className="rounded-md border border-line bg-bg">{options.length > 12 && <input className="w-full border-b border-line bg-transparent px-3 py-2 outline-none" placeholder="Ara" value={s} onChange={(e) => setS(e.target.value)} />}<div className="scroll max-h-52 p-1">{list.map((o) => <label key={o.value} className="flex min-h-9 items-center gap-3 rounded-sm px-2 hover:bg-panel"><input type="checkbox" checked={value.includes(o.value)} onChange={(e) => set(e.target.checked ? [...value, o.value] : value.filter((x) => x !== o.value))} />{o.label}</label>)}</div></div>;
}

/* ── Veri tablosu ── */
export interface Col<T> { h: string; get: (r: T) => ReactNode; val?: (r: T) => string | number | null; money?: boolean; right?: boolean; hide?: boolean }
export function DataTable<T extends { id: string | number }>({ cols, rows, empty, file, onRow, dim, search, tools, limit = 200 }: { cols: Col<T>[]; rows: T[] | undefined; empty: string; file?: string; onRow?: (r: T) => void; dim?: (r: T) => boolean; search?: (r: T) => string; tools?: ReactNode; limit?: number }) {
  const [s, setS] = useState(''); const [max, setMax] = useState(limit); if (!rows) return <Loading />;
  const list = s && search ? rows.filter((r) => fold(search(r)).includes(fold(s))) : rows;
  return <div>{(search || file || tools) && <div className="mb-3 flex flex-wrap items-center gap-2">{search && <SearchBox value={s} set={setS} />}{tools}<span className="flex-1" />{file && <Btn size="sm" v="ghost" disabled={!rows.length} onClick={() => exportExcel(`${file}.xlsx`, [sheet(file, cols, list)])}><Download size={16} />Excel</Btn>}</div>}
    {!list.length ? <Empty>{s ? 'Aramaya uyan kayıt yok.' : empty}</Empty> : <div className="overflow-x-auto rounded-md bg-bg2"><table className="w-full border-collapse text-left"><thead><tr className="text-sm text-mute">{cols.map((c) => <th key={c.h} className={cx('border-b border-line px-3 py-2.5 font-medium whitespace-nowrap', (c.right || c.money) && 'text-right', c.hide && 'hidden md:table-cell')}>{c.h}</th>)}</tr></thead>
      <tbody>{list.slice(0, max).map((r) => <tr key={r.id} onClick={onRow && (() => onRow(r))} className={cx('border-b border-[#262524] last:border-0', onRow && 'cursor-pointer hover:bg-card', dim?.(r) && 'text-mute')}>{cols.map((c, i) => <td key={c.h} className={cx('px-3 py-2.5 align-top', (c.right || c.money) && 'num text-right whitespace-nowrap', c.hide && 'hidden md:table-cell')}>{i === 0 && onRow ? <button className="text-left font-medium" onClick={(e) => { e.stopPropagation(); onRow(r); }}>{c.get(r)}</button> : c.get(r)}</td>)}</tr>)}</tbody></table></div>}
    {list.length > max && <Btn className="mt-3" onClick={() => setMax(max + limit)}>{list.length - max} kayıt daha göster</Btn>}</div>;
}
export const sheet = <T,>(name: string, cols: Col<T>[], rows: T[]): Sheet => { const c = cols.filter((x) => x.val); return { name, head: c.map((x) => x.h), rows: rows.map((r) => c.map((x) => x.val!(r))), money: c.flatMap((x, i) => (x.money ? [i] : [])) }; };
export const SearchBox = ({ value, set, placeholder = 'Ara', className }: { value: string; set: (s: string) => void; placeholder?: string; className?: string }) => <span className={cx('relative block w-full sm:w-64', className)}><Search size={17} className="absolute top-1/2 left-3 -translate-y-1/2 text-mute" /><input type="search" aria-label={placeholder} className="field !pl-10" placeholder={placeholder} value={value} onChange={(e) => set(e.target.value)} /></span>;
export const Empty = ({ children }: { children: ReactNode }) => <div className="rounded-md bg-bg2 px-5 py-10 text-center text-mute">{children}</div>;
export const Loading = () => <div className="grid gap-2" aria-label="Yükleniyor">{[0, 1, 2].map((i) => <div key={i} className="h-11 animate-pulse rounded-md bg-bg2" />)}</div>;
export const Tag = ({ c = 'mute', children }: { c?: 'mute' | 'ok' | 'warn' | 'bad' | 'info' | 'gold'; children: ReactNode }) => <span className={cx('inline-flex items-center rounded-sm px-2 py-0.5 text-[13px] font-medium whitespace-nowrap', { mute: 'bg-panel text-mute', ok: 'bg-[#1b3325] text-[#8fd8a8]', warn: 'bg-[#3d2713] text-[#ffb57a]', bad: 'bg-[#3a1d1a] text-[#ffa99d]', info: 'bg-[#1a2c40] text-[#9cc6f5]', gold: 'bg-[#352b1a] text-gold2' }[c])}>{children}</span>;
export function Tabs<T extends string>({ tabs, value, set }: { tabs: [T, string][]; value: T; set: (t: T) => void }) {
  return <div role="tablist" className="noscroll mb-5 flex gap-1 overflow-x-auto border-b border-line">{tabs.map(([k, l]) => <button key={k} role="tab" aria-selected={k === value} onClick={() => set(k)} className={cx('-mb-px min-h-11 border-b-2 px-3.5 whitespace-nowrap transition-colors', k === value ? 'border-gold font-medium text-ink' : 'border-transparent text-mute hover:text-ink')}>{l}</button>)}</div>;
}
export const Stepper = ({ value, set, min = 1, max = 99 }: { value: number; set: (n: number) => void; min?: number; max?: number }) => <span className="inline-flex items-center rounded-md bg-panel"><button aria-label="Azalt" className="grid size-10 place-items-center disabled:opacity-35" disabled={value <= min} onClick={() => set(value - 1)}><Minus size={16} /></button><span className="num w-7 text-center text-[17px]">{value}</span><button aria-label="Artır" className="grid size-10 place-items-center disabled:opacity-35" disabled={value >= max} onClick={() => set(value + 1)}><Plus size={16} /></button></span>;
export const Page = ({ title, actions, children, sub }: { title: string; actions?: ReactNode; children: ReactNode; sub?: ReactNode }) => <div className="scroll h-full"><div className="mx-auto max-w-[1500px] px-4 py-5 md:px-6"><div className="mb-5 flex flex-wrap items-center gap-x-4 gap-y-3"><div className="min-w-0 flex-1"><h1 className="text-[22px] font-semibold">{title}</h1>{sub && <p className="mt-0.5 max-w-3xl text-mute">{sub}</p>}</div>{actions && <div className="flex flex-wrap gap-2">{actions}</div>}</div>{children}</div></div>;
/** Tek bir büyük kart duvarı yerine, çizgilerle ayrılmış ölçü şeridi. */
export const Figures = ({ items }: { items: { l: string; v: ReactNode; c?: string; s?: ReactNode }[] }) => <dl className="mb-5 grid grid-cols-2 gap-px overflow-hidden rounded-md bg-line max-sm:[&>*:last-child:nth-child(odd)]:col-span-2 md:flex">{items.map((i) => <div key={i.l} className="min-w-0 flex-1 bg-bg2 px-4 py-3"><dt className="text-sm text-mute">{i.l}</dt><dd className={cx('num mt-0.5 truncate text-[22px] leading-tight', i.c)}>{i.v}</dd>{i.s && <dd className="mt-0.5 truncate text-sm text-mute">{i.s}</dd>}</div>)}</dl>;
export const PrintBtn = ({ onClick }: { onClick: () => void }) => <Btn onClick={onClick}><Printer size={17} />Yazdır / PDF</Btn>;

export function useQuery<T>(fn: () => Promise<T>, deps: unknown[], topics: string[] = []): { data: T | undefined; reload: () => Promise<void>; error: string } {
  const [data, setData] = useState<T>(); const [error, setError] = useState(''); const n = useRef(0); const f = useRef(fn); f.current = fn; const t = useStore((s) => topics.map((x) => s.ticks[x] ?? 0).join());
  const reload = useCallback(async () => { const my = ++n.current; try { const d = await f.current(); if (my === n.current) { setData(() => d); setError(''); } } catch (e) { if (my === n.current) setError(e instanceof Error ? e.message : 'Hata'); } }, []);
  // eslint-disable-next-line react-hooks/exhaustive-deps
  useEffect(() => { reload(); }, [...deps, t, reload]);
  return { data, reload, error };
}
export const ErrorNote = ({ error, retry }: { error: string; retry: () => void }) => error ? <div role="alert" className="mb-4 flex items-center gap-3 rounded-md bg-[#3a1d1a] px-4 py-3 text-[#ffb3a8]"><span className="flex-1">{error}</span><Btn size="sm" onClick={retry}>Yeniden dene</Btn></div> : null;
export function Toasts() {
  const l = useStore((s) => s.toasts); const I = { ok: Check, err: AlertTriangle, info: Info };
  return <div aria-live="polite" className="pointer-events-none fixed inset-x-3 top-[max(12px,env(safe-area-inset-top))] z-[60] flex flex-col items-center gap-2 md:top-auto md:right-auto md:bottom-5 md:left-5 md:w-96 md:items-start">{l.map((t) => { const Icon = I[t.kind]; return <div key={t.id} className="pop flex w-full max-w-sm items-start gap-3 rounded-md border border-line bg-panel px-4 py-3 shadow-[0_12px_32px_rgba(0,0,0,.55)]"><Icon size={19} className={cx('mt-0.5 shrink-0', t.kind === 'ok' ? 'text-ok' : t.kind === 'err' ? 'text-bad' : 'text-gold')} /><div className="min-w-0"><p className="font-medium">{t.text}</p>{t.sub && <p className="line-clamp-2 text-sm text-mute">{t.sub}</p>}</div></div>; })}</div>;
}
export const saved = (t = 'Kaydedildi') => toast(t);
