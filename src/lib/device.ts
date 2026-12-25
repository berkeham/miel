'use client';
import { del } from 'idb-keyval';
import { AppError, sb } from './supabase';
import { boot, flushOutbox, setState } from './store';
export interface Person { id: string; name: string; role: string; has_pin: boolean }
const ls = (k: string) => { try { return localStorage.getItem(k); } catch { return null; } };
export const deviceToken = () => ls('miel-device');
export const lockMinutes = () => Number(ls('miel-lock-min') ?? 3);
export const setDevice = (t: string | null) => { if (t) localStorage.setItem('miel-device', t); else { localStorage.removeItem('miel-device'); localStorage.removeItem('miel-locked'); setState({ locked: false }); } setState({ shared: !!t }); };
export function setLocked(on: boolean) { if (on) localStorage.setItem('miel-locked', '1'); else { localStorage.removeItem('miel-locked'); if (!navigator.onLine) localStorage.setItem('miel-relock', '1'); } setState({ locked: on }); }
async function call<T>(body: object): Promise<T> {
  let r: Response; try { r = await fetch('/api/switch', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ token: deviceToken(), ...body }), signal: AbortSignal.timeout(12000) }); } catch { throw new AppError('Bağlantı yok. Hesap değiştirmek için internet gerekir.', undefined, true); }
  const j = await r.json().catch(() => ({})); if (r.status === 403) setDevice(null); if (!r.ok) throw new AppError(j.message ?? 'Sunucu hatası.'); return j;
}
export const people = async () => (await call<{ staff: Person[] }>({ action: 'list' })).staff;
export async function switchTo(employee: string, pin: string) {
  const { code } = await call<{ code: string }>({ employee, pin });
  await flushOutbox().catch(() => {}); // önceki kişinin bekleyen siparişleri kendi adıyla gitsin
  const old = (await sb.auth.getSession()).data.session?.access_token;
  const r = await sb.auth.verifyOtp({ token_hash: code, type: 'magiclink' }); if (r.error) throw new AppError(r.error.status === 429 ? 'Çok sık hesap değiştirildi. Bir dakika bekleyin.' : 'Oturum açılamadı. Yeniden deneyin.');
  if (old) sb.auth.admin.signOut(old, 'local').catch(() => {});
  await del('profile').catch(() => {}); setState({ profile: null, register: null, tasks: [], boot: 'loading' }); setLocked(false); await boot();
}
