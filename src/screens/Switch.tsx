'use client';
import { useEffect, useRef, useState } from 'react';
import { ChevronLeft, Delete } from 'lucide-react';
import { people, setLocked, switchTo, type Person } from '@/lib/device';
import { useStore } from '@/lib/store';
import { Btn, cx } from '@/ui/kit';
/** Ortak kasa: isme dokun, PIN gir. 6. rakamda kendiliğinden geçer. */
export default function Switch({ onClose, onPassword }: { onClose?: () => void; onPassword?: () => void }) {
  const [l, setL] = useState<Person[] | null>(null), [who, setWho] = useState<Person | null>(null), [pin, setPin] = useState(''), [err, setErr] = useState(''), [busy, setBusy] = useState(false); const me = useStore((s) => s.profile), online = useStore((s) => s.online); const lock = useRef(false);
  const load = () => { setErr(''); people().then(setL, (e) => setErr(e.message)); }; useEffect(load, []); useEffect(() => { if (online) load(); }, [online]);
  const go = async (p: string) => { if (!who || lock.current) return; lock.current = true; setBusy(true); setErr(''); try { await switchTo(who.id, p); onClose?.(); } catch (e) { setErr(e instanceof Error ? e.message : 'Hata'); setPin(''); } finally { lock.current = false; setBusy(false); } };
  const key = (k: string) => { if (busy) return; setErr(''); const n = k === 'del' ? pin.slice(0, -1) : (pin + k).slice(0, 6); setPin(n); if (n.length === 6 && k !== 'del') go(n); };
  const kb = useRef(key); kb.current = key; useEffect(() => { const f = (e: KeyboardEvent) => { if (e.key === 'Escape') { if (who) { setWho(null); setPin(''); setErr(''); } else onClose?.(); } else if (who && /^\d$/.test(e.key)) kb.current(e.key); else if (who && e.key === 'Backspace') kb.current('del'); }; window.addEventListener('keydown', f); return () => window.removeEventListener('keydown', f); }, [who, onClose]);
  return <div role="dialog" aria-modal="true" aria-label="Hesap değiştir" className="scroll fixed inset-0 z-40 bg-bg"><div className="mx-auto flex min-h-full max-w-4xl flex-col items-center justify-center px-5 py-8">
    <img src="/miel-gold.svg" alt="Miel Coffee" className="mb-9 w-48" />
    {!who ? <><h1 className="mb-6 text-2xl font-semibold">Kim kullanıyor?</h1>
      {l ? <div className="flex w-full flex-wrap justify-center gap-3">{l.map((p) => <button key={p.id} disabled={!p.has_pin} onClick={() => { setWho(p); setErr(''); setPin(''); }} className={cx('flex min-h-[76px] w-full items-center gap-4 rounded-md px-4 text-left transition-colors disabled:opacity-50 sm:w-[250px]', p.id === me?.id ? 'bg-[#352b1a] hover:bg-[#42351f]' : 'bg-card hover:bg-hover')}><span className="grid size-11 shrink-0 place-items-center rounded-full bg-gold font-semibold text-[#17130b]">{p.name.split(' ').map((x) => x[0]).slice(0, 2).join('')}</span><span className="min-w-0"><span className="block truncate text-[17px] font-medium">{p.name}</span><span className="block text-sm text-mute">{p.has_pin ? p.role : 'PIN belirlenmemiş'}</span></span></button>)}</div> : !err && <p className="text-mute">Yükleniyor…</p>}</>
      : <><button onClick={() => { setWho(null); setPin(''); setErr(''); }} className="mb-2 flex min-h-11 items-center gap-1 text-mute hover:text-ink"><ChevronLeft size={20} />Başka biri</button><h1 className="text-2xl font-semibold">{who.name}</h1><p className="mt-1 text-mute">{busy ? 'Hesap açılıyor…' : 'PIN girin'}</p>
        <div className="my-6 flex gap-3.5" aria-label={`${pin.length} rakam girildi`}>{[0, 1, 2, 3, 4, 5].map((i) => <span key={i} className={cx('size-4 rounded-full', i < pin.length ? 'bg-gold' : 'bg-panel')} />)}</div>
        <div className="grid grid-cols-3 gap-2">{['1', '2', '3', '4', '5', '6', '7', '8', '9', '', '0', 'del'].map((k, i) => k ? <button key={k} disabled={busy} aria-label={k === 'del' ? 'Sil' : k} onClick={() => key(k)} className="num grid h-16 w-[88px] place-items-center rounded-md bg-card text-2xl hover:bg-hover active:bg-panel disabled:opacity-50">{k === 'del' ? <Delete size={22} /> : k}</button> : <span key={i} />)}</div></>}
    {err && <p role="alert" className="mt-6 rounded-md bg-[#3a1d1a] px-4 py-2.5 text-[#ffb3a8]">{err}</p>}
    <div className="mt-9 flex flex-wrap justify-center gap-2">{onClose && <Btn v="ghost" onClick={onClose}>Vazgeç</Btn>}{onPassword && <Btn v="ghost" onClick={onPassword}>Şifreyle giriş</Btn>}{!l && err && <Btn onClick={load}>Yeniden dene</Btn>}{!online && me && !onClose && <Btn onClick={() => setLocked(false)}>Bağlantı yok: {me.name} olarak sipariş almaya devam et</Btn>}</div></div></div>;
}
