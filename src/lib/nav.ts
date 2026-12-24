'use client';
import { useSyncExternalStore } from 'react';
/** Tek kabuklu yönlendirme: sayfa geçişi sunucuya gitmez, çevrimdışı da çalışır. */
const ev = 'miel-nav';
const sub = (f: () => void) => { window.addEventListener('popstate', f); window.addEventListener(ev, f); return () => { window.removeEventListener('popstate', f); window.removeEventListener(ev, f); }; };
export const usePath = () => useSyncExternalStore(sub, () => location.pathname, () => '/');
export function go(path: string, replace = false) { if (path !== location.pathname) window.history[replace ? 'replaceState' : 'pushState']({}, '', path); window.dispatchEvent(new Event(ev)); }
