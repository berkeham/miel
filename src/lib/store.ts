'use client';
import { useSyncExternalStore } from 'react';
import { get as idbGet, set as idbSet, del as idbDel } from 'idb-keyval';
import { sb, rpc, q, AppError } from './supabase';
import { fold, tl, uuid } from './format';
import { chime } from './sound';
import { autoPrint } from './print';
import type { MyTask } from './tasks';
import type { Brand, CartLine, Category, Group, Method, OptionGroup, Order, Pending, Product, Profile, Session, Settings, Station, Table } from './types';

interface State {
  boot: 'loading' | 'setup' | 'login' | 'noaccess' | 'ready' | 'error'; bootError?: string;
  profile: Profile | null; settings: Settings; tables: Table[]; groups: Group[]; categories: Category[]; products: Product[]; optionGroups: OptionGroup[]; stations: Station[]; methods: Method[]; brands: Brand[];
  orders: Record<string, Order>; register: { open: boolean; session?: Session; last_drawer?: number | null } | null; outbox: Pending[]; drafts: Record<string, CartLine[]>;
  online: boolean; live: boolean; now: number; ticks: Record<string, number>; toasts: { id: string; text: string; kind: 'ok' | 'err' | 'info'; sub?: string }[]; muted: boolean; shared: boolean; locked: boolean; tasks: MyTask[];
}
const defaults: Settings = { name: 'Miel Coffee', logo_url: null, address: null, phone: null, email: null, hours: null, currency: 'TRY', timezone: 'Europe/Istanbul', day_start_hour: 5, prices_include_tax: true, tax_rate: null, long_open_minutes: 120, receipt_footer: '', receipt_width_mm: 80, auto_print_kitchen: true, auto_print_receipt: false, notify_sound: true, notify_toast: true, accent: '#D6AD62', density: 'normal', auto_print_mode: 'new', order_show_minutes: 10 };
let state: State = { boot: 'loading', profile: null, settings: defaults, tables: [], groups: [], categories: [], products: [], optionGroups: [], stations: [], methods: [], brands: [], orders: {}, register: null, outbox: [], drafts: {}, online: true, live: false, now: Date.now(), ticks: {}, toasts: [], muted: false, shared: false, locked: false, tasks: [] };
const listeners = new Set<() => void>();
export const getState = () => state;
export function setState(p: Partial<State> | ((s: State) => Partial<State>)) { state = { ...state, ...(typeof p === 'function' ? p(state) : p) }; listeners.forEach((l) => l()); }
const subscribe = (l: () => void) => { listeners.add(l); return () => { listeners.delete(l); }; };
/** Seçici, değişmediği sürece aynı referansı döndürmeli (state alanı seçin, yeni nesne üretmeyin). */
export function useStore<T>(sel: (s: State) => T): T { return useSyncExternalStore(subscribe, () => sel(state), () => sel(state)); }
export const can = (p: string) => state.profile?.perms.includes(p) ?? false;
export const useCan = (p: string) => useStore((s) => s.profile?.perms.includes(p) ?? false);

export function toast(text: string, kind: 'ok' | 'err' | 'info' = 'ok', sub?: string) {
  const id = uuid(); setState((s) => ({ toasts: [...s.toasts.slice(-3), { id, text, kind, sub }] }));
  setTimeout(() => setState((s) => ({ toasts: s.toasts.filter((t) => t.id !== id) })), kind === 'err' ? 6500 : 3800);
}
export const fail = (e: unknown) => { const m = e instanceof Error ? e.message : String(e); toast(m, 'err'); };

/* ── Veri yükleme ── */
const cache = { get: async <T,>(k: string) => { try { return await idbGet<T>(k); } catch { return undefined; } }, set: (k: string, v: unknown) => { idbSet(k, v).catch(() => {}); } };
export async function loadCatalog() {
  const [settings, groups, tables, categories, products, og, stations, methods, brands] = await Promise.all([
    q<Settings>(sb.from('business_settings').select('*').single()), q<Group[]>(sb.from('table_groups').select('*').order('sort')), q<Table[]>(sb.from('tables').select('*').eq('active', true).order('sort')),
    q<Category[]>(sb.from('categories').select('*').order('sort')), q<(Product & { product_option_groups: { group_id: string }[] })[]>(sb.from('products').select('*, product_option_groups(group_id)').is('deleted_at', null).order('sort').order('name')),
    q<OptionGroup[]>(sb.from('option_groups').select('*, options:product_options(*)').order('sort')), q<Station[]>(sb.from('stations').select('*').order('sort')), q<Method[]>(sb.from('payment_methods').select('*').order('sort')), q<Brand[]>(sb.from('meal_card_brands').select('*').order('sort').order('name')),
  ]);
  const p = products.map(({ product_option_groups, ...x }) => ({ ...x, groups: product_option_groups.map((g) => g.group_id), search: fold(`${x.name} ${x.subgroup ?? ''}`) }));
  og.forEach((g) => g.options.sort((a, b) => a.sort - b.sort));
  const cat = { settings, groups, tables, categories, products: p, optionGroups: og, stations, methods, brands };
  setState(cat); cache.set('catalog', cat);
}
/** Kapanan satışlar, sipariş ekranındaki süre dolana kadar elde tutulur. */
const visible = (o: Order) => o.status === 'open' || (o.status === 'closed' && Date.now() - Date.parse(o.closed_at!) < (state.settings.order_show_minutes + 1) * 60000);
export function mergeOrders(list: Order[], full = false) {
  setState((s) => {
    const next = full ? {} as Record<string, Order> : { ...s.orders };
    for (const o of list) { const cur = s.orders[o.id]; const best = cur && cur.version > o.version ? cur : o; if (visible(best)) next[o.id] = best; else delete next[o.id]; }
    cache.set('orders', next); return { orders: next };
  });
  if (state.boot === 'ready') autoPrint(list);
}
export async function loadOrders() { if (can('floor.view')) mergeOrders(await rpc<Order[]>('open_orders'), true); }
export async function loadRegister() { setState({ register: await rpc('register_status') }); }
/** Bana verilen, cevap bekleyen görevler. Süre, telefonun saatinden bağımsız olsun diye sunucudan "kalan saniye" olarak gelir. */
export async function loadTasks() {
  const me = state.profile?.id; if (!me) return; const l = await rpc<(Omit<MyTask, 'due'> & { left: number })[]>('my_tasks', { p_seen: document.visibilityState === 'visible' }); if (state.profile?.id !== me) return;
  const next = l.map(({ left, ...t }) => ({ ...t, due: Date.now() + left * 1000 })), fresh = next.filter((t) => !state.tasks.some((x) => x.id === t.id)); setState({ tasks: next });
  if (fresh.length) { if (fresh.some((t) => t.due > Date.now())) toast('Yeni göreviniz var', 'info', fresh[0].text); if (!state.muted) chime('bill'); }
}
/** Kasa kapalı görünüyorsa engellemeden önce sunucuya sorar. */
export async function registerOpen() { if (!state.register?.open) await loadRegister(); if (!state.register?.open) throw new AppError('Kasa açık değil. Önce “Kasa ve Ödemeler” ekranından kasa açılışı yapın.'); }
export async function loadProfile() {
  const p = await rpc<Profile | null>('my_profile'); setState({ profile: p, boot: p ? 'ready' : 'noaccess' }); cache.set('profile', p); return p;
}
const tick = (t: string) => setState((s) => ({ ticks: { ...s.ticks, [t]: (s.ticks[t] ?? 0) + 1 } }));

/* ── Canlı bağlantı ── */
interface Feed { topic: string; kind: string; ref: string | null; label: string | null; actor: string | null; actor_name: string | null; detail: string | null }
const ids = new Set<string>(); let idTimer: ReturnType<typeof setTimeout> | undefined; const timers: Record<string, ReturnType<typeof setTimeout>> = {};
const later = (k: string, ms: number, f: () => Promise<unknown>) => { clearTimeout(timers[k]); timers[k] = setTimeout(() => f().catch(() => {}), ms); };
function onFeed(e: Feed) {
  const s = state, mine = e.actor === s.profile?.id;
  if (e.topic === 'order' && e.ref) {
    const known = ids; known.add(e.ref); clearTimeout(idTimer);
    idTimer = setTimeout(async () => { const l = [...ids]; ids.clear(); try { const got = await rpc<Order[]>('get_orders', { p_ids: l }); mergeOrders(got); } catch { later('orders', 1500, loadOrders); } }, 40);
    if (!mine) {
      const desk = can('payment.take') || can('kitchen.update');
      const note = (t: string, sub?: string, sound: 'order' | 'ready' | 'bill' = 'order') => { if (s.settings.notify_toast) toast(t, 'info', sub); if (s.settings.notify_sound && !s.muted) chime(sound); };
      if (e.kind === 'new_batch' && desk) note(`${e.label} · yeni sipariş`, `${e.actor_name}: ${e.detail}`);
      if (e.kind === 'bill' && can('payment.take')) note(`${e.label} hesap istiyor`, e.actor_name ?? undefined, 'bill');
    }
    if (['payment', 'closed', 'refund'].includes(e.kind)) later('register', 150, loadRegister);
  }
  if (e.topic === 'register' || e.topic === 'finance') later('register', 150, loadRegister);
  if (e.topic === 'catalog' || e.topic === 'settings') later('catalog', 400, loadCatalog);
  if (e.topic === 'staff') later('staff', 400, async () => { await loadProfile(); await loadOrders(); });
  if (e.topic === 'stock' && e.kind === 'low' && can('stock.view')) toast(`Stok azaldı: ${e.label}`, 'info', `Kalan ${e.detail}`);
  if (e.topic === 'task') {
    later('tasks', 100, loadTasks);
    if (!mine && can('task.manage') && s.settings.notify_toast) { if (e.kind === 'done') toast(`${e.actor_name} görevi yaptı`, 'info'); if (e.kind === 'declined') toast(`${e.actor_name} görevi şu an yapamıyor`, 'info'); if (e.kind === 'late') toast('Bir görevin süresi doldu', 'info'); }
  }
  later('tick-' + e.topic, 120, async () => tick(e.topic));
}
let channel: ReturnType<typeof sb.channel> | null = null, channelNo = 0;
export async function resync() { await Promise.allSettled([loadOrders(), loadRegister(), loadTasks()]); await flushOutbox(); }
function connect() {
  if (channel) sb.removeChannel(channel);
  const no = ++channelNo;
  channel = sb.channel(`miel-feed-${no}`).on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'change_feed' }, (p) => onFeed(p.new as Feed))
    .subscribe((st) => { if (no !== channelNo) return; const live = st === 'SUBSCRIBED'; if (live !== state.live) setState({ live }); if (live) { resync(); setTimeout(resync, 3500); } }); // ikinci eşitleme: abonelik onayı ile dinlemenin başlaması arasındaki boşluk
}

/* ── Çevrimdışı kuyruk ──
   Sipariş önce cihaza yazılır, sonra gönderilir. Kimliği (batch id) cihazda üretildiği için kaç kez denenirse denensin veritabanında bir kez oluşur. */
async function saveOutbox(list: Pending[]) {
  setState({ outbox: list });
  try { await idbSet('outbox', list); localStorage.removeItem('miel-outbox'); } catch { localStorage.setItem('miel-outbox', JSON.stringify(list)); }
}
export async function submitOrder(target: { table_id: string | null; order_id: string | null; label: string }, items: CartLine[]): Promise<'sent' | 'queued'> {
  const p = state.profile!; const entry: Pending = { id: uuid(), ...target, items, at: new Date().toISOString(), user: p.id, by: p.name };
  await saveOutbox([...state.outbox, entry]); await flushOutbox();
  const left = state.outbox.find((x) => x.id === entry.id);
  if (left?.error) { const msg = left.error; await saveOutbox(state.outbox.filter((x) => x.id !== entry.id)); throw new AppError(msg); }
  return left ? 'queued' : 'sent';
}
let flushing: Promise<void> | null = null;
export function flushOutbox(): Promise<void> {
  if (flushing) return flushing.then(() => (state.outbox.some((x) => !x.error && x.user === state.profile?.id) && state.online ? doFlush() : undefined));
  return doFlush();
}
function doFlush() {
  const run = async () => {
    for (const e of [...state.outbox]) {
      if (e.error || e.user !== state.profile?.id) continue;
      try {
        const r = await rpc<{ order: Order }>('send_order', { p_batch_id: e.id, p_table_id: e.table_id, p_order_id: e.order_id, p_type: e.table_id ? 'table' : 'self', p_client_at: e.at, p_items: e.items.map((i) => ({ product_id: i.product_id, qty: i.qty, note: i.note || null, options: i.options.map((o) => o.id) })) }, 9000);
        mergeOrders([r.order]); await saveOutbox(state.outbox.filter((x) => x.id !== e.id)); if (!state.online) setState({ online: true });
      } catch (x) {
        if (x instanceof AppError && (x.network || x.hint === 'auth')) { setState({ online: x.network ? false : state.online }); break; }
        await saveOutbox(state.outbox.map((y) => (y.id === e.id ? { ...y, error: x instanceof Error ? x.message : 'Bilinmeyen hata' } : y)));
      }
    }
  };
  flushing = (navigator.locks ? navigator.locks.request('miel-outbox', run) : run()).then(() => {}).finally(() => { flushing = null; }) as Promise<void>;
  return flushing;
}
export const retryPending = async (id: string) => { await saveOutbox(state.outbox.map((x) => (x.id === id ? { ...x, error: undefined } : x))); await flushOutbox(); };
export const dropPending = (id: string) => saveOutbox(state.outbox.filter((x) => x.id !== id));

/* ── Gönderilmemiş sepetler ── */
export function setDraft(key: string, lines: CartLine[]) {
  setState((s) => { const d = { ...s.drafts }; if (lines.length) d[key] = lines; else delete d[key]; try { localStorage.setItem('miel-drafts', JSON.stringify(d)); } catch {} return { drafts: d }; });
}
export function setMuted(muted: boolean) { setState({ muted }); localStorage.setItem('miel-muted', muted ? '1' : ''); }

/* ── Başlangıç ── */
let started = false;
export async function boot() {
  if (!started) {
    started = true;
    try { setState({ drafts: JSON.parse(localStorage.getItem('miel-drafts') || '{}'), muted: !!localStorage.getItem('miel-muted'), shared: !!localStorage.getItem('miel-device'), locked: !!localStorage.getItem('miel-device') && !!localStorage.getItem('miel-locked') }); } catch {}
    const ob = (await cache.get<Pending[]>('outbox')) ?? JSON.parse(localStorage.getItem('miel-outbox') || '[]'); setState({ outbox: ob });
    window.addEventListener('online', () => { setState({ online: true, locked: state.locked || !!localStorage.getItem('miel-relock') }); localStorage.removeItem('miel-relock'); resync(); }); window.addEventListener('offline', () => setState({ online: false, live: false }));
    document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'visible' && state.boot === 'ready') resync(); });
    let n = 0;
    setInterval(() => {
      if (state.boot !== 'ready') return; n++;
      if (state.outbox.some((x) => !x.error)) flushOutbox();
      if (document.visibilityState === 'visible' && (!state.live || !state.online || n % 12 === 0)) Promise.all([loadOrders(), loadRegister()]).then(() => { if (!state.online) { setState({ online: true }); flushOutbox(); } }, (e) => { if (e instanceof AppError && e.network) setState({ online: false }); });
      if (n % 5 === 0 && document.visibilityState === 'visible' && state.online) loadProfile().catch(() => {}); // hesabı kapatılan veya yetkisi değişen personel
      if (n % 4 === 0) setState({ now: Date.now() }); if (n % 12 === 6 && document.visibilityState === 'visible' && state.online) loadTasks().catch(() => {});
    }, 5000);
    sb.auth.onAuthStateChange((ev) => { if (ev === 'SIGNED_OUT') { channelNo++; if (channel) { sb.removeChannel(channel); channel = null; } setState({ boot: 'login', profile: null, orders: {}, register: null, live: false, tasks: [] }); idbDel('orders').catch(() => {}); idbDel('profile').catch(() => {}); } });
  }
  const { data } = await sb.auth.getSession();
  if (!data.session) {
    try { setState({ boot: (await rpc<boolean>('needs_setup')) ? 'setup' : 'login' }); } catch { setState({ boot: 'login' }); } return;
  }
  // Önce cihazdaki son hali göster (çevrimdışı açılış), sonra güncelle
  const [cp, cc, co] = await Promise.all([cache.get<Profile>('profile'), cache.get<Partial<State>>('catalog'), cache.get<Record<string, Order>>('orders')]);
  if (cp && cc) setState({ ...cc, profile: cp, orders: co ?? {}, boot: 'ready', now: Date.now() });
  try { if (!(await loadProfile())) return; await loadCatalog(); await Promise.all([loadOrders(), loadRegister()]); setState({ now: Date.now(), online: true }); }
  catch (e) { if (state.boot !== 'ready') setState({ boot: 'error', bootError: e instanceof Error ? e.message : 'Hata' }); else if (e instanceof AppError && e.network) setState({ online: false }); else fail(e); }
  if (state.boot === 'ready') { connect(); flushOutbox(); }
}
export async function signOut() {
  const n = state.outbox.filter((x) => x.user === state.profile?.id).length;
  if (n) throw new AppError(`${n} sipariş henüz gönderilmedi. İnternet gelip gönderilmeden çıkış yapmayın.`);
  await import('./push').then((p) => p.dropPush()).catch(() => {}); // telefon başkasına geçerse eski kişinin görevleri gelmesin
  await sb.auth.signOut({ scope: 'local' });
}
export const discountText = (o: Order) => (o.discount ? `−${tl(o.discount)}` : '');
