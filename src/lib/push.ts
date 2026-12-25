'use client';
import { rpc } from './supabase';
export const isIOS = () => /iPhone|iPad|iPod/.test(navigator.userAgent) || (/Macintosh/.test(navigator.userAgent) && navigator.maxTouchPoints > 1);
/** ok: izin var · ask: sorulabilir · denied: kapatılmış · install: iPhone'da önce ana ekrana eklenmeli · no: desteklenmiyor */
export function pushState(): 'ok' | 'ask' | 'denied' | 'install' | 'no' {
  if (!('serviceWorker' in navigator) || !('PushManager' in window) || !('Notification' in window)) return isIOS() && !(navigator as { standalone?: boolean }).standalone ? 'install' : 'no';
  return Notification.permission === 'granted' ? 'ok' : Notification.permission === 'denied' ? 'denied' : 'ask';
}
const bytes = (s: string) => Uint8Array.from(atob(s.replace(/-/g, '+').replace(/_/g, '/')), (c) => c.charCodeAt(0));
/** İzin verilmişse bu telefonu giriş yapan kişiye bağlar. */
export async function savePush() {
  if (pushState() !== 'ok') return; const { key } = await fetch('/api/push').then((r) => r.json()); if (!key) throw new Error('Bildirim hazır değil.');
  const reg = await navigator.serviceWorker.ready; let sub = await reg.pushManager.getSubscription(); const want = bytes(key), have = sub?.options.applicationServerKey ? new Uint8Array(sub.options.applicationServerKey) : null;
  if (sub && have && (have.length !== want.length || have.some((x, i) => x !== want[i]))) { await sub.unsubscribe(); sub = null; }
  sub ??= await reg.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: want }); const j = sub.toJSON();
  await rpc('push_save', { p_endpoint: sub.endpoint, p_p256dh: j.keys!.p256dh, p_auth: j.keys!.auth });
}
export async function askPush() { const p = await Notification.requestPermission(); if (p !== 'granted') throw new Error('Bildirim izni verilmedi. Telefon ayarlarından Miel için bildirimleri açabilirsiniz.'); await savePush(); }
export async function dropPush() { if (!('serviceWorker' in navigator)) return; const sub = await (await navigator.serviceWorker.getRegistration())?.pushManager?.getSubscription(); if (sub) { await rpc('push_remove', { p_endpoint: sub.endpoint }).catch(() => {}); await sub.unsubscribe().catch(() => {}); } }
