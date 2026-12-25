'use client';
import { useEffect, useRef, useState } from 'react';
import { BellRing, Camera, ClipboardCheck } from 'lucide-react';
import { fail, signOut, toast, useStore } from '@/lib/store';
import { isMobile } from '@/lib/print';
import { askPush, pushState, savePush } from '@/lib/push';
import { answerTask, claimTask, declineTask, shrink, type MyTask } from '@/lib/tasks';
import { Btn, cx, Modal } from './kit';

function useClock(on: boolean) { const [n, setN] = useState(() => Date.now()); useEffect(() => { if (!on) return; setN(Date.now()); const t = setInterval(() => setN(Date.now()), 1000); return () => clearInterval(t); }, [on]); return n; }
const leftText = (ms: number) => { const s = Math.max(0, Math.ceil(ms / 1000)); return s >= 60 ? `${Math.ceil(s / 60)} dk kaldı` : `${s} sn kaldı`; };
/** Bekleyen görevler: süre dolana kadar üstte şerit, dolunca (ortak kasa ve yönetici hariç) tam ekran kilit. */
export default function TaskGate() {
  const tasks = useStore((s) => s.tasks), shared = useStore((s) => s.shared), online = useStore((s) => s.online), admin = useStore((s) => s.profile!.is_admin); const now = useClock(tasks.length > 0); const [open, setOpen] = useState(false);
  useEffect(() => { if (!tasks.length) setOpen(false); }, [tasks.length]); if (!tasks.length) return null;
  const late = tasks.filter((t) => t.due <= now), lock = late.length > 0 && !shared && !admin && online, first = tasks[0];
  const list = (l: MyTask[]) => <div className="grid gap-4">{l.map((t) => <TaskCard key={t.id} t={t} now={now} />)}</div>;
  return <>
    <button onClick={() => setOpen(true)} className={cx('flex min-h-12 shrink-0 items-center gap-3 px-4 py-2 text-left', late.length ? 'bg-[#5a211b] text-[#ffd0c8]' : 'bg-[#352b1a] text-gold2')}><ClipboardCheck size={20} className="shrink-0" /><span className="min-w-0 flex-1 truncate font-medium">{tasks.length > 1 ? `${tasks.length} görev: ` : 'Görev: '}{first.text}</span><span className="num shrink-0 text-sm">{first.due <= now ? 'Süre doldu' : leftText(first.due - now)}</span></button>
    {open && !lock && <Modal title={tasks.length > 1 ? 'Görevleriniz' : 'Göreviniz'} onClose={() => setOpen(false)}>{list(tasks)}</Modal>}
    {lock && <div role="alertdialog" aria-label="Görev bekliyor" className="scroll fixed inset-0 z-[60] overflow-y-auto bg-bg px-4 pt-[max(24px,env(safe-area-inset-top))] pb-[max(24px,env(safe-area-inset-bottom))]"><div className="mx-auto max-w-md"><h1 className="text-2xl font-semibold">Görevin süresi doldu</h1><p className="mt-1 mb-5 text-mute">Cevap verince Miel kaldığınız yerden devam eder.</p>{list(late)}<button className="mt-8 min-h-11 text-sm text-mute underline" onClick={() => signOut().catch(fail)}>Hesaptan çık</button></div></div>}</>;
}
function TaskCard({ t, now }: { t: MyTask; now: number }) {
  const [text, setText] = useState(''); const [photo, setPhoto] = useState<{ blob: Blob; url: string } | null>(null); const [no, setNo] = useState(false); const [why, setWhy] = useState(''); const [busy, setBusy] = useState(false); const input = useRef<HTMLInputElement>(null), lock = useRef(false);
  useEffect(() => () => { if (photo) URL.revokeObjectURL(photo.url); }, [photo]);
  const run = async (f: () => Promise<unknown>, done: string) => { if (lock.current) return; lock.current = true; setBusy(true); try { await f(); toast(done); } catch (e) { fail(e); } finally { lock.current = false; setBusy(false); } };
  const take = async (f?: File) => { if (!f) return; setBusy(true); try { const blob = await shrink(f); setPhoto({ blob, url: URL.createObjectURL(blob) }); } catch (e) { fail(e); } finally { setBusy(false); if (input.current) input.current.value = ''; } };
  const send = () => run(() => answerTask(t, text.trim(), photo?.blob ?? null), 'Cevabınız gönderildi'); const phone = isMobile();
  return <article className="rounded-md bg-card p-4"><p className="flex justify-between gap-3 text-sm text-mute"><span>{t.by}</span><span className={cx('num', t.due <= now && 'text-bad')}>{t.due <= now ? 'Süre doldu' : leftText(t.due - now)}</span></p><p className="mt-1 text-lg leading-snug font-medium whitespace-pre-wrap">{t.text}</p>{t.redo_note && <p className="mt-2 rounded-sm bg-[#3d2713] px-3 py-2 text-[#ffc795]">Tekrar istendi: {t.redo_note}</p>}
    {no ? <div className="mt-4"><label className="block"><span className="mb-1.5 block text-sm text-mute">Neden şu an yapamıyorsunuz?</span><textarea className="field min-h-20" aria-label="Neden" maxLength={300} value={why} onChange={(e) => setWhy(e.target.value)} /></label><div className="mt-3 flex gap-2"><Btn v="ghost" className="flex-1" onClick={() => setNo(false)}>Geri</Btn><Btn className="flex-1" disabled={busy || why.trim().length < 3} onClick={() => run(() => declineTask(t.id, why.trim()), 'Yöneticiye iletildi')}>Gönder</Btn></div></div>
      : t.need_claim ? <div className="mt-4 grid gap-2"><p className="text-sm text-mute">Birinin yapması yeterli.</p><Btn v="primary" size="lg" disabled={busy} onClick={() => run(() => claimTask(t.id), 'Görev sizde')}>Ben yapıyorum</Btn><Btn v="ghost" onClick={() => setNo(true)}>Şu an yapamıyorum</Btn></div>
      : <div className="mt-4 grid gap-3">
        {t.kind === 'photo' && (phone ? <><input ref={input} type="file" accept="image/*" capture="environment" aria-label="Fotoğraf çek" className="sr-only" tabIndex={-1} onChange={(e) => take(e.target.files?.[0])} />{photo && <img src={photo.url} alt="Çektiğiniz fotoğraf" className="max-h-72 w-full rounded-md object-contain" />}<Btn v={photo ? 'plain' : 'primary'} size="lg" disabled={busy} onClick={() => input.current?.click()}><Camera size={20} />{photo ? 'Yeniden çek' : 'Fotoğraf çek'}</Btn></> : <p className="rounded-sm bg-panel px-3 py-2">Bu görev fotoğraf istiyor. Telefonunuzdan Miel’e girip çekin.</p>)}
        {(t.kind === 'text' || (t.kind === 'photo' && photo)) && <textarea className="field min-h-20" aria-label="Cevabınız" placeholder={t.kind === 'text' ? 'Cevabınızı yazın' : 'Not ekleyin (isteğe bağlı)'} maxLength={1000} value={text} onChange={(e) => setText(e.target.value)} />}
        {(t.kind !== 'photo' || photo) && <Btn v="primary" size="lg" disabled={busy || (t.kind === 'text' && !text.trim())} onClick={send}>{busy ? 'Gönderiliyor…' : t.kind === 'done' ? 'Yaptım' : 'Gönder'}</Btn>}
        <Btn v="ghost" disabled={busy} onClick={() => setNo(true)}>Şu an yapamıyorum</Btn></div>}</article>;
}
/** Kişisel telefonda bir kez bildirim izni ister. Ortak kasada sorulmaz. */
export function PushBar() {
  const shared = useStore((s) => s.shared), me = useStore((s) => s.profile!.id); const [st, setSt] = useState<ReturnType<typeof pushState>>('no');
  useEffect(() => { if (shared) return; const s = pushState(); let hid = 0; try { hid = Number(localStorage.getItem('miel-push-later') ?? 0); } catch {} if (s === 'ok') savePush().catch(() => {}); setSt((s === 'ask' || s === 'install') && Date.now() - hid > 86400000 ? s : 'no'); }, [shared, me]);
  if (shared || (st !== 'ask' && st !== 'install')) return null; const later = () => { try { localStorage.setItem('miel-push-later', String(Date.now())); } catch {} setSt('no'); };
  return <div className="flex shrink-0 items-center gap-3 bg-panel px-4 py-2 text-sm"><BellRing size={18} className="shrink-0 text-gold" /><span className="min-w-0 flex-1">{st === 'ask' ? 'Görevler telefonunuza bildirim olarak gelsin.' : 'Bildirim almak için: Safari’de Paylaş > Ana Ekrana Ekle, sonra Miel’i o simgeden açın.'}</span>{st === 'ask' && <Btn size="sm" v="primary" onClick={async () => { await askPush().finally(() => setSt('no')); toast('Bildirimler açıldı'); }}>İzin ver</Btn>}<button className="min-h-9 px-1 text-mute" onClick={later}>Sonra</button></div>;
}
