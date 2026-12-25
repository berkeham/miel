/* Miel service worker: uygulama kabuğu, yazı tipleri ve menü görselleri çevrimdışı da açılır. API istekleri asla önbelleğe alınmaz. */
const V = 'miel-v1', SHELL = '/';
self.addEventListener('install', (e) => { e.waitUntil(caches.open(V).then((c) => c.add(new Request(SHELL, { cache: 'reload' })))); self.skipWaiting(); });
self.addEventListener('activate', (e) => { e.waitUntil(caches.keys().then((k) => Promise.all(k.filter((x) => x !== V).map((x) => caches.delete(x)))).then(() => self.clients.claim())); });
self.addEventListener('message', (e) => { if (e.data?.type === 'precache') e.waitUntil(caches.open(V).then((c) => Promise.allSettled(e.data.urls.map(async (u) => { if (!(await c.match(u))) await c.add(u); })))); });
self.addEventListener('fetch', (e) => {
  const u = new URL(e.request.url); if (e.request.method !== 'GET' || u.origin !== location.origin || u.pathname.startsWith('/api/')) return;
  if (e.request.mode === 'navigate') {
    e.respondWith(fetch(e.request).then((r) => { if (r.ok) { const c = r.clone(); caches.open(V).then((x) => x.put(SHELL, c)); } return r; }).catch(() => caches.match(SHELL))); return;
  }
  if (/^\/(_next\/static|menu)\/|\.(svg|png|webp|woff2)$/.test(u.pathname)) e.respondWith(caches.match(e.request).then((hit) => hit || fetch(e.request).then((r) => { if (r.ok) { const c = r.clone(); caches.open(V).then((x) => x.put(e.request, c)); } return r; })));
});
/* Görev bildirimleri: uygulama kapalıyken de gelir; dokununca Miel açılır. */
self.addEventListener('push', (e) => { let d = {}; try { d = e.data.json(); } catch {} e.waitUntil(self.registration.showNotification(d.title || 'Miel', { body: d.body || '', tag: d.tag || undefined, renotify: !!d.tag, icon: '/icon-192.png', badge: '/icon-192.png', lang: 'tr', vibrate: [200, 100, 200], data: { url: d.url || '/' } })); });
self.addEventListener('notificationclick', (e) => { e.notification.close(); const url = new URL(e.notification.data?.url || '/', location.origin).href; e.waitUntil(self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then((l) => { const c = l[0]; if (!c) return self.clients.openWindow(url); if (!url.endsWith('/')) c.postMessage({ type: 'go', path: new URL(url).pathname }); return c.focus(); })); });
