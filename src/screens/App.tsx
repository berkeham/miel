'use client';
import { lazy, Suspense, useEffect, useState, type ComponentType } from 'react';
import { BarChart3, Bell, BellOff, Boxes, ArrowLeftRight, CalendarClock, ClipboardCheck, ChefHat, ChevronLeft, ClipboardList, FolderTree, History, LayoutDashboard, LayoutGrid, LogOut, Menu, PanelLeft, Settings as Cog, ShoppingBag, Tags, Truck, UserRound, Users, Wallet, WalletCards, WifiOff } from 'lucide-react';
import { boot, fail, flushOutbox, setMuted, signOut, toast, useStore, dropPending, retryPending, loadProfile } from '@/lib/store';
import { configured, rpc, sb, AppError } from '@/lib/supabase';
import { go, usePath } from '@/lib/nav';
import { dur, minutesSince, time, today, dayLong } from '@/lib/format';
import { Btn, confirm, cx, form, FormHost, Loading, Modal, Toasts } from '@/ui/kit';
import { Login, Setup, Logo } from './Auth'; import Switch from './Switch'; import Keyboard from '@/ui/Keyboard'; import TaskGate, { PushBar } from '@/ui/TaskGate';
import { lockMinutes, setLocked } from '@/lib/device';
import Floor from './Floor'; import TableScreen from './TableScreen'; import SelfSale from './SelfSale'; import Orders from './Orders';
const Overview = lazy(() => import('./Overview')), Register = lazy(() => import('./Register')), Products = lazy(() => import('./Products')), Categories = lazy(() => import('./Categories')), Stock = lazy(() => import('./Stock')), Suppliers = lazy(() => import('./Suppliers')), Finance = lazy(() => import('./Finance')), Staff = lazy(() => import('./Staff')), Shifts = lazy(() => import('./Shifts')), Campaigns = lazy(() => import('./Campaigns')), Reports = lazy(() => import('./Reports')), Audit = lazy(() => import('./Audit')), Tasks = lazy(() => import('./Tasks')), SettingsPage = lazy(() => import('./Settings'));

interface Entry { path: string; label: string; icon: ComponentType<{ size?: number; className?: string }>; perm: string[]; el: ComponentType }
const NAV: Entry[] = [
  { path: '/genel-bakis', label: 'Genel Bakış', icon: LayoutDashboard, perm: ['revenue.view', 'report.view'], el: Overview },
  { path: '/masalar', label: 'Masalar', icon: LayoutGrid, perm: ['floor.view'], el: Floor },
  { path: '/self-satis', label: 'Self Satış', icon: ShoppingBag, perm: ['selfsale.use'], el: SelfSale },
  { path: '/siparisler', label: 'Siparişler', icon: ChefHat, perm: ['floor.view'], el: Orders },
  { path: '/kasa', label: 'Kasa ve Ödemeler', icon: Wallet, perm: ['register.view', 'register.manage'], el: Register },
  { path: '/urunler', label: 'Ürünler ve Menü', icon: ClipboardList, perm: ['catalog.manage', 'catalog.price', 'catalog.delete'], el: Products },
  { path: '/kategoriler', label: 'Kategoriler', icon: FolderTree, perm: ['catalog.manage'], el: Categories },
  { path: '/stok', label: 'Stok Yönetimi', icon: Boxes, perm: ['stock.view'], el: Stock },
  { path: '/tedarikciler', label: 'Tedarikçiler', icon: Truck, perm: ['supplier.manage'], el: Suppliers },
  { path: '/gelir-gider', label: 'Gelir ve Giderler', icon: WalletCards, perm: ['finance.view'], el: Finance },
  { path: '/personel', label: 'Personel', icon: Users, perm: ['staff.view'], el: Staff },
  { path: '/vardiyalar', label: 'Vardiyalar', icon: CalendarClock, perm: [], el: Shifts },
  { path: '/gorevler', label: 'Görevler', icon: ClipboardCheck, perm: ['task.manage'], el: Tasks },
  { path: '/kampanyalar', label: 'Kampanyalar', icon: Tags, perm: ['campaign.manage'], el: Campaigns },
  { path: '/raporlar', label: 'Raporlar', icon: BarChart3, perm: ['report.view'], el: Reports },
  { path: '/islem-gecmisi', label: 'İşlem Geçmişi', icon: History, perm: ['audit.view'], el: Audit },
  { path: '/ayarlar', label: 'Ayarlar', icon: Cog, perm: ['settings.manage'], el: SettingsPage },
];
export default function App() {
  const st = useStore((s) => s.boot), err = useStore((s) => s.bootError), accent = useStore((s) => s.settings.accent); const [mounted, setMounted] = useState(false);
  useEffect(() => {
    setMounted(true); if (configured) boot().catch(fail);
    if ('serviceWorker' in navigator) navigator.serviceWorker.addEventListener('message', (e) => { if (e.data?.type === 'go' && typeof e.data.path === 'string') go(e.data.path); });
    if ('serviceWorker' in navigator && process.env.NODE_ENV === 'production') navigator.serviceWorker.register('/sw.js').then(() => navigator.serviceWorker.ready).then((r) => { const urls = performance.getEntriesByType('resource').map((x) => x.name).filter((u) => u.startsWith(location.origin + '/_next/static')); r.active?.postMessage({ type: 'precache', urls }); }).catch(() => {});
  }, []);
  useEffect(() => { document.documentElement.style.setProperty('--gold', accent); }, [accent]);
  if (!mounted || (configured && st === 'loading')) return <div className="grid h-dvh place-items-center"><Logo className="w-44 animate-pulse" /></div>;
  if (!configured) return <Center title="Bağlantı ayarları eksik">Sunucuda NEXT_PUBLIC_SUPABASE_URL ve NEXT_PUBLIC_SUPABASE_KEY tanımlanmalı. Kurulum kılavuzunun 3. adımına bakın.</Center>;
  return <>{st === 'setup' ? <Setup /> : st === 'login' ? <LoginGate /> : st === 'noaccess' ? <Center title="Hesabınız kapalı" action={<Btn onClick={() => sb.auth.signOut({ scope: 'local' })}>Başka hesapla gir</Btn>}>Bu hesap pasif durumda. Yöneticinize başvurun.</Center> : st === 'error' ? <Center title="Sisteme ulaşılamadı" action={<Btn v="primary" onClick={() => boot()}>Yeniden dene</Btn>}>{err}</Center> : <Shell />}<FormHost /><Toasts /><Keyboard /></>;
}
const Center = ({ title, children, action }: { title: string; children: React.ReactNode; action?: React.ReactNode }) => <div className="grid h-dvh place-items-center p-6"><div className="max-w-sm"><Logo className="mb-8 w-40" /><h1 className="mb-2 text-xl font-semibold">{title}</h1><p className="mb-5 text-mute">{children}</p>{action}</div></div>;

function LoginGate() { const shared = useStore((s) => s.shared); const [pw, setPw] = useState(false); return shared && !pw ? <Switch onPassword={() => setPw(true)} /> : <Login />; }
/** Ortak kasada belirli süre dokunulmazsa ekran kilitlenir; işlemler yanlış kişinin adına yazılmaz. */
function useIdleLock(shared: boolean) {
  useEffect(() => { if (!shared) return; let last = Date.now(); const hit = () => { last = Date.now(); }; const ev = ['pointerdown', 'keydown', 'wheel'] as const; ev.forEach((e) => window.addEventListener(e, hit, { passive: true })); const t = setInterval(() => { const m = lockMinutes(); if (m > 0 && navigator.onLine && Date.now() - last > m * 60000) setLocked(true); }, 5000); return () => { clearInterval(t); ev.forEach((e) => window.removeEventListener(e, hit)); }; }, [shared]);
}
function Shell() {
  const shared = useStore((s) => s.shared), locked = useStore((s) => s.locked); useIdleLock(shared && !locked);
  if (shared && locked) return <Switch />; return <Main />;
}
function Main() {
  const path = usePath(), me = useStore((s) => s.profile)!; const allowed = NAV.filter((n) => !n.perm.length || n.perm.some((p) => me.perms.includes(p)));
  const [slim, setSlim] = useState(false); const [more, setMore] = useState(false); useEffect(() => setSlim(localStorage.getItem('miel-slim') === '1'), []);
  const home = me.perms.includes('floor.view') ? '/masalar' : allowed[0].path; const cur = allowed.find((n) => path === n.path || path.startsWith(n.path + '/'));
  useEffect(() => { if (!cur) go(home, true); }, [cur, home]); useEffect(() => setMore(false), [path]);
  const inTable = path.startsWith('/masalar/'); const El = cur?.el ?? Floor; const dock = allowed.filter((n) => ['/masalar', '/self-satis', '/siparisler', '/kasa'].includes(n.path)).slice(0, 4);
  return <div className="flex h-dvh flex-col md:flex-row">
    <nav aria-label="Ana menü" className={cx('hidden shrink-0 flex-col bg-bg2 md:flex', slim ? 'w-[62px]' : 'w-[212px]')}>
      <div className="flex h-[58px] items-center px-4">{slim ? <img src="/icon-192.png" alt="Miel" className="-ml-1 size-9 rounded-md" /> : <Logo className="w-[132px]" />}</div>
      <div className="noscroll flex-1 overflow-y-auto px-2 pb-2">{allowed.map((n) => <button key={n.path} onClick={() => go(n.path)} title={slim ? n.label : undefined} aria-current={n === cur ? 'page' : undefined} className={cx('flex min-h-[39px] w-full items-center gap-3 rounded-md px-3 text-left transition-colors', n === cur ? 'bg-[#352b1a] font-medium text-gold2' : 'text-mute hover:bg-card hover:text-ink')}><n.icon size={18} className="shrink-0" />{!slim && <span className="truncate">{n.label}</span>}</button>)}</div>
      <button onClick={() => { setSlim(!slim); localStorage.setItem('miel-slim', slim ? '0' : '1'); }} aria-label={slim ? 'Menüyü genişlet' : 'Menüyü daralt'} className="flex h-11 items-center gap-3 px-5 text-mute hover:text-ink"><PanelLeft size={18} />{!slim && 'Daralt'}</button>
    </nav>
    <div className="flex min-h-0 min-w-0 flex-1 flex-col">
      <TopBar title={cur?.label ?? ''} hideOnPhone={inTable} /><Banner /><TaskGate /><PushBar />
      <main className="min-h-0 flex-1">{inTable && cur ? <TableScreen id={path.split('/')[2]} /> : <Suspense fallback={<div className="p-6"><Loading /></div>}><El key={cur?.path} /></Suspense>}</main>
    </div>
    {!inTable && <nav aria-label="Alt menü" className="flex shrink-0 border-t border-line bg-bg2 pb-[env(safe-area-inset-bottom)] md:hidden">{dock.map((n) => <button key={n.path} onClick={() => go(n.path)} aria-current={n === cur ? 'page' : undefined} className={cx('flex min-h-[58px] flex-1 flex-col items-center justify-center gap-0.5 text-[13px]', n === cur ? 'text-gold2' : 'text-mute')}><n.icon size={22} />{n.label.split(' ')[0]}</button>)}<button onClick={() => setMore(true)} className="flex min-h-[58px] flex-1 flex-col items-center justify-center gap-0.5 text-[13px] text-mute"><Menu size={22} />Menü</button></nav>}
    {more && <Modal title={me.name} onClose={() => setMore(false)}><div className="mb-4 grid gap-1">{allowed.filter((n) => !dock.includes(n)).map((n) => <button key={n.path} onClick={() => go(n.path)} className="flex min-h-12 items-center gap-3 rounded-md px-2 text-left hover:bg-panel"><n.icon size={20} className="text-gold" />{n.label}</button>)}</div><UserMenu /></Modal>}
  </div>;
}
function TopBar({ title, hideOnPhone }: { title: string; hideOnPhone: boolean }) {
  const s = useStore((x) => x.settings), me = useStore((x) => x.profile)!, reg = useStore((x) => x.register), live = useStore((x) => x.live), online = useStore((x) => x.online), shared = useStore((x) => x.shared), now = useStore((x) => x.now), muted = useStore((x) => x.muted); const [menu, setMenu] = useState(false); const [sw, setSw] = useState(false);
  return <header className={cx('h-[58px] shrink-0 items-center gap-3 border-b border-[#262524] px-4 md:flex md:px-5', hideOnPhone ? 'hidden' : 'flex')}>
    <div className="min-w-0 flex-1"><p className="truncate font-semibold">{title}</p><p className="hidden truncate text-[13px] text-mute md:block">{s.name} · {dayLong(today(s.day_start_hour))}</p></div>
    <span className="num hidden text-lg md:block">{time(new Date(now).toISOString())}</span>
    {reg && <span className={cx('hidden rounded-sm px-2.5 py-1 text-sm lg:block', reg.open ? 'bg-[#1b3325] text-[#8fd8a8]' : 'bg-[#3d2713] text-[#ffb57a]')}>{reg.open ? 'Kasa açık' : 'Kasa kapalı'}</span>}
    <span className={cx('flex items-center gap-1.5 text-sm', !online ? 'text-bad' : live ? 'text-ok' : 'text-warn')} title="Diğer cihazlarla bağlantı"><span className="size-2 rounded-full bg-current" />{!online ? 'Çevrimdışı' : live ? 'Canlı' : 'Bağlanıyor'}</span>
    <Btn v="ghost" size="sm" className="!px-2.5" title={muted ? 'Sesi aç' : 'Sesi kapat'} onClick={() => { setMuted(!muted); toast(muted ? 'Sipariş sesi açık' : 'Sipariş sesi kapalı', 'info'); }}>{muted ? <BellOff size={19} /> : <Bell size={19} />}</Btn>
    {shared && <Btn v="primary" size="sm" onClick={() => setSw(true)}><ArrowLeftRight size={17} />Hesap değiştir</Btn>}{sw && <Switch onClose={() => setSw(false)} />}
    <button onClick={() => setMenu(true)} className="flex min-h-10 items-center gap-2.5 rounded-md px-2 hover:bg-card"><span className="grid size-8 place-items-center rounded-full bg-[#352b1a] text-sm font-semibold text-gold2">{me.name.split(' ').map((x) => x[0]).slice(0, 2).join('')}</span><span className="hidden text-left leading-tight lg:block"><span className="block text-sm font-medium">{me.name}</span><span className="block text-[13px] text-mute">{me.role_name}</span></span></button>
    {menu && <Modal title={me.name} onClose={() => setMenu(false)}><UserMenu /></Modal>}
  </header>;
}
function UserMenu() {
  const me = useStore((s) => s.profile)!, now = useStore((s) => s.now);
  const pass = () => form({ title: 'Şifremi değiştir', submit: 'Değiştir', fields: [{ key: 'old', label: 'Mevcut şifre', type: 'password', required: true, auto: true }, { key: 'a', label: 'Yeni şifre (en az 8 karakter)', type: 'password', required: true }, { key: 'b', label: 'Yeni şifre tekrar', type: 'password', required: true }], run: async (v) => {
    if (v.a.length < 8) throw new Error('Yeni şifre en az 8 karakter olmalı.'); if (v.a !== v.b) throw new Error('Yeni şifreler aynı değil.'); const { data } = await sb.auth.getUser(); const r = await sb.auth.signInWithPassword({ email: data.user!.email!, password: v.old }); if (r.error) throw new Error('Mevcut şifre hatalı.'); const u = await sb.auth.updateUser({ password: v.a }); if (u.error) throw new Error('Şifre değiştirilemedi: ' + u.error.message); toast('Şifreniz değişti'); } });
  const pin = () => form({ title: 'PIN’im', submit: 'Kaydet', intro: <p className="text-mute">Ortak kasada hesabınıza bu PIN ile geçersiniz. Yetkiniz olan işlemleri de bununla onaylarsınız. Kimseyle paylaşmayın.</p>, fields: [{ key: 'p', label: '6 haneli PIN', type: 'password', required: true, auto: true }], run: async (v) => { await rpc('set_my_pin', { p_pin: v.p }); await loadProfile(); toast('PIN kaydedildi'); } });
  return <div className="grid gap-2"><p className="mb-1 text-mute">{me.role_name} · {me.username}</p>
    <Btn onClick={async () => { await rpc('clock', { p_in: !me.on_shift }); await loadProfile(); toast(me.on_shift ? 'Mesainiz bitti' : 'Mesainiz başladı'); }}><CalendarClock size={18} />{me.on_shift ? `Mesaiyi bitir (${dur(minutesSince(me.on_shift, now))})` : 'Mesaiyi başlat'}</Btn>
    <Btn onClick={() => { pass(); }}><UserRound size={18} />Şifremi değiştir</Btn><Btn onClick={() => { pin(); }}>{me.has_pin ? 'PIN’imi değiştir' : 'PIN belirle'}</Btn><Btn v="danger" onClick={signOut}><LogOut size={18} />Çıkış yap</Btn></div>;
}
function Banner() {
  const ob = useStore((s) => s.outbox), online = useStore((s) => s.online), me = useStore((s) => s.profile)!; const bad = ob.filter((x) => x.error), wait = ob.filter((x) => !x.error), foreign = wait.filter((x) => x.user !== me.id); const [open, setOpen] = useState(false);
  if (online && !ob.length) return null;
  return <><button onClick={() => (ob.length ? setOpen(true) : undefined)} className={cx('flex min-h-11 shrink-0 items-center gap-3 px-4 text-left text-sm', bad.length ? 'bg-[#4a2420] text-[#ffc4bb]' : 'bg-[#3d2713] text-[#ffc795]')}><WifiOff size={17} className="shrink-0" /><span className="flex-1">{bad.length ? `${bad.length} sipariş kabul edilmedi. Görmek için dokunun.` : foreign.length ? `${foreign[0].by} adına ${foreign.length} bekleyen sipariş var; göndermek için o hesapla girin.` : wait.length ? `Bağlantı yok. ${wait.length} sipariş bu cihazda güvende, bağlantı gelince gönderilecek.` : 'Bağlantı yok. Sipariş girmeye devam edebilirsiniz; ödeme için bağlantı gerekir.'}</span></button>
    {open && <Modal title="Bekleyen siparişler" onClose={() => setOpen(false)} foot={<Btn onClick={() => flushOutbox()}>Şimdi gönder</Btn>}>{!ob.length && <p className="text-mute">Bütün siparişler gönderildi.</p>}{ob.map((p) => <div key={p.id} className="mb-3 rounded-md bg-card p-4"><p className="flex justify-between font-medium"><span>{p.label}</span><span className="num text-mute">{time(p.at)}</span></p><p className="text-mute">{p.items.map((i) => `${i.qty}x ${i.name}`).join(', ')}</p>{p.error && <><p className="my-2 text-bad">{p.error}</p><div className="flex gap-2"><Btn size="sm" onClick={() => retryPending(p.id)}>Yeniden dene</Btn><Btn size="sm" v="danger" onClick={async () => { await confirm('Bekleyen siparişi sil', `${p.label} için girilen sipariş bu cihazdan silinir.`, 'Sil', () => dropPending(p.id)); }}>Sil</Btn></div></>}</div>)}</Modal>}</>;
}
export const BackBtn = ({ to }: { to: string }) => <button aria-label="Geri" onClick={() => go(to)} className="-ml-2 grid size-11 shrink-0 place-items-center rounded-md hover:bg-card"><ChevronLeft size={24} /></button>;
export { AppError };
