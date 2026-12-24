import type { MetadataRoute } from 'next';
export default function manifest(): MetadataRoute.Manifest {
  return { id: '/', name: 'Miel Coffee Management', short_name: 'Miel', description: 'Miel Coffee adisyon, kasa ve işletme yönetimi', start_url: '/', scope: '/', display: 'standalone', background_color: '#101010', theme_color: '#101010', lang: 'tr',
    icons: [{ src: '/icon-192.png', sizes: '192x192', type: 'image/png' }, { src: '/icon-512.png', sizes: '512x512', type: 'image/png' }, { src: '/icon-maskable.png', sizes: '512x512', type: 'image/png', purpose: 'maskable' }] };
}
