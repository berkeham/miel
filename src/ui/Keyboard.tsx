'use client';
import { memo, useCallback, useEffect, useRef, useState } from 'react';
import { ArrowBigUp, ChevronDown, Delete } from 'lucide-react';
import { useStore } from '@/lib/store';
import { isMobile } from '@/lib/print';
import { cx } from './kit';

type Field = HTMLInputElement | HTMLTextAreaElement;
const TEXT = ['text', 'search', 'password', 'email', 'tel', 'url', ''];
const isField = (e: EventTarget | null): e is Field => e instanceof HTMLTextAreaElement || (e instanceof HTMLInputElement && TEXT.includes(e.getAttribute('type') ?? '') && !e.readOnly && !e.disabled);
/** Elle seçilmediyse: ortak kasada ve dokunmatik Windows bilgisayarda açık. Telefon ve tabletin kendi klavyesi kullanılır. */
export const keyboardOn = () => { if (isMobile()) return false; const v = localStorage.getItem('miel-kb'); return v ? v === '1' : !!localStorage.getItem('miel-device') || (/Windows/.test(navigator.userAgent) && navigator.maxTouchPoints > 0); };
export const setKeyboard = (on: boolean) => { localStorage.setItem('miel-kb', on ? '1' : '0'); window.dispatchEvent(new Event('miel-kb')); };

/** React'in izlediği değeri bozmadan, imlecin olduğu yere yazar. */
function edit(el: Field, text: string | null) {
  const v = el.value, s = el.selectionStart ?? v.length, e = el.selectionEnd ?? v.length; const from = text === null && s === e ? Math.max(0, s - 1) : s; const next = v.slice(0, from) + (text ?? '') + v.slice(e);
  if (next === v || (el.maxLength > 0 && next.length > el.maxLength)) return;
  Object.getOwnPropertyDescriptor(el instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype, 'value')!.set!.call(el, next); const at = from + (text?.length ?? 0);
  try { el.setSelectionRange(at, at); } catch {} el.dispatchEvent(new Event('input', { bubbles: true })); try { if (el.value === next) el.setSelectionRange(at, at); } catch {}
}
const LETTERS = ['1234567890', 'qwertyuıopğü', 'asdfghjklşi', 'zxcvbnmöç'].map((r) => [...r]), SYMBOLS = ['1234567890', '!@#$%&*()+=', '-_/\\:;\'"?~', '.,<>[]{}|'].map((r) => [...r]);
const fields = (el: Field) => [...((el.closest('form') ?? el.closest('[role=dialog]') ?? el.parentElement)?.querySelectorAll<HTMLElement>('input,textarea') ?? [])].filter((x) => isField(x) && x.offsetParent !== null) as Field[];

export default function Keyboard() {
  const shared = useStore((s) => s.shared); const [on, setOn] = useState(false); const [el, setEl] = useState<Field | null>(null); const [num, setNum] = useState(false); const [shift, setShift] = useState(false); const [sym, setSym] = useState(false); const cur = useRef<Field | null>(null); cur.current = el;
  useEffect(() => { const f = () => setOn(keyboardOn()); f(); window.addEventListener('miel-kb', f); return () => window.removeEventListener('miel-kb', f); }, [shared]);
  useEffect(() => {
    if (!on) { setEl(null); return; } let down = false, t: ReturnType<typeof setTimeout> | undefined;
    // Yerleşim, parmak ekrandan kalktıktan sonra değişir; aksi halde dokunulan düğme kayar ve dokunuş boşa gider.
    const sync = () => { clearTimeout(t); t = setTimeout(() => { if (down) return; const a = document.activeElement; if (isField(a) && !a.closest('[data-nokb]') && !(a.dataset.kb === 'pad' && innerWidth >= 768)) { const m = a.dataset.mode ?? ''; setNum(m === 'decimal' || m === 'numeric' || a.type === 'tel'); if (cur.current !== a) { setShift(false); setSym(false); } setEl(a); } else setEl(null); }, 30); };
    const mark = (a: Field) => { if (a.dataset.mode === undefined) { a.dataset.mode = a.getAttribute('inputmode') ?? ''; } if (!a.closest('[data-nokb]')) a.setAttribute('inputmode', 'none'); };
    const pd = (e: PointerEvent) => { down = true; const a = (e.target as HTMLElement).closest?.('input,textarea'); if (isField(a)) { mark(a); if (a === document.activeElement && !cur.current) sync(); } }; const pu = () => { down = false; sync(); };
    const fi = (e: FocusEvent) => { if (isField(e.target)) mark(e.target); sync(); }; const kd = (e: KeyboardEvent) => { if (e.isTrusted && e.key.length === 1 && !e.ctrlKey && !e.altKey) setEl(null); };
    window.addEventListener('pointerdown', pd, true); window.addEventListener('pointerup', pu, true); window.addEventListener('pointercancel', pu, true); document.addEventListener('focusin', fi); document.addEventListener('focusout', sync); window.addEventListener('keydown', kd, true); sync();
    const mo = new MutationObserver(() => { if (cur.current && !cur.current.isConnected) sync(); }); mo.observe(document.body, { childList: true, subtree: true }); if (isField(document.activeElement)) mark(document.activeElement);
    return () => { clearTimeout(t); mo.disconnect(); window.removeEventListener('pointerdown', pd, true); window.removeEventListener('pointerup', pu, true); window.removeEventListener('pointercancel', pu, true); document.removeEventListener('focusin', fi); document.removeEventListener('focusout', sync); window.removeEventListener('keydown', kd, true); };
  }, [on]);
  useEffect(() => { const h = document.documentElement; if (!el) { h.removeAttribute('data-kb'); return; } h.setAttribute('data-kb', num ? 'num' : 'text'); el.scrollIntoView({ block: 'nearest' }); }, [el, num]);
  const tap = useCallback((k: string) => {
    const a = cur.current; if (!a) return;
    if (k === 'back') return edit(a, null); if (k === 'shift') return setShift((x) => !x); if (k === 'sym') return setSym((x) => !x); if (k === 'hide') { a.blur(); return setEl(null); }
    if (k === 'next') { const l = fields(a), n = l[l.indexOf(a) + 1]; if (n) { n.focus(); if (n.value) n.select(); } else { a.blur(); setEl(null); } return; }
    edit(a, k); if (k.length === 1 && k !== ' ') setShift(false);
  }, []);
  if (!on || !el) return null; const l = fields(el), more = l.indexOf(el) >= 0 && l.indexOf(el) < l.length - 1; const up = (c: string) => (shift && !sym ? c.toLocaleUpperCase('tr-TR') : c); const rows = sym ? SYMBOLS : LETTERS; const K = 'flex-1';
  return <div data-testid="keyboard" onPointerDown={(e) => e.preventDefault()} onMouseDown={(e) => e.preventDefault()} className="fixed inset-x-0 bottom-0 z-[70] flex h-[var(--kb)] flex-col gap-1.5 border-t border-line bg-[#0b0b0b] p-2 select-none [touch-action:none]">
    {num ? <div className="mx-auto grid w-full max-w-xl flex-1 grid-cols-4 gap-1.5">{['7', '8', '9', 'back', '4', '5', '6', '-', '1', '2', '3', 'next', ',', '0', '00', 'hide'].map((k) => <Key key={k} k={k} tap={tap} gold={k === 'next'} label={k === 'next' ? (more ? 'İleri' : 'Tamam') : undefined} big />)}</div>
      : <>{rows.map((r, i) => <div key={i} className={cx('flex min-h-0 flex-1 gap-1.5', i === 2 && 'px-[2.5%]')}>{i === 3 && <Key k="shift" tap={tap} on={shift} className="flex-[1.6]" />}{r.map((c) => <Key key={c} k={up(c)} tap={tap} className={K} />)}{i === 3 && <Key k="back" tap={tap} className="flex-[1.6]" />}</div>)}
        <div className="flex min-h-0 flex-1 gap-1.5"><Key k="sym" tap={tap} label={sym ? 'ABC' : '?!#'} className="flex-[1.4]" /><Key k="@" tap={tap} className={K} /><Key k="," tap={tap} className={K} /><Key k=" " tap={tap} label="Boşluk" className="flex-[5]" /><Key k="." tap={tap} className={K} /><Key k="-" tap={tap} className={K} /><Key k="next" tap={tap} gold label={more ? 'İleri' : 'Tamam'} className="flex-[1.8]" /><Key k="hide" tap={tap} className="flex-[1.2]" /></div></>}
  </div>;
}
const NAMES: Record<string, string> = { back: 'Sil', shift: 'Büyük harf', hide: 'Klavyeyi kapat', ' ': 'Boşluk' };
/** Parmak değer değmez yazar; silme tuşu basılı tutulunca tekrarlar. */
const Key = memo(function Key({ k, tap, label, className, on, gold, big }: { k: string; tap: (k: string) => void; label?: string; className?: string; on?: boolean; gold?: boolean; big?: boolean }) {
  const t = useRef<ReturnType<typeof setTimeout>>(undefined); const stop = () => clearTimeout(t.current); useEffect(() => stop, []);
  const press = () => { tap(k); if (k === 'back') { const again = () => { tap(k); t.current = setTimeout(again, 55); }; t.current = setTimeout(again, 420); } };
  return <button type="button" tabIndex={-1} aria-label={label ?? NAMES[k] ?? k} onPointerDown={(e) => { e.preventDefault(); press(); }} onPointerUp={stop} onPointerLeave={stop} onPointerCancel={stop} onContextMenu={(e) => e.preventDefault()}
    className={cx('grid min-w-0 place-items-center rounded-md active:bg-gold active:text-[#17130b]', gold ? 'bg-gold font-semibold text-[#17130b]' : on ? 'bg-[#4a3b20] text-gold2' : ['back', 'shift', 'hide', 'sym'].includes(k) ? 'bg-[#1c1c1c]' : 'bg-panel', big ? 'num text-[26px]' : label ? 'text-[15px]' : 'text-[21px]', className)}>{k === 'back' ? <Delete size={23} /> : k === 'shift' ? <ArrowBigUp size={23} /> : k === 'hide' ? <ChevronDown size={24} /> : (label ?? k)}</button>;
});
