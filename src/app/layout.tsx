import type { Metadata, Viewport } from 'next';
import '@fontsource/barlow/latin-400.css'; import '@fontsource/barlow/latin-ext-400.css'; import '@fontsource/barlow/latin-500.css'; import '@fontsource/barlow/latin-ext-500.css';
import '@fontsource/barlow/latin-600.css'; import '@fontsource/barlow/latin-ext-600.css'; import '@fontsource/barlow-semi-condensed/latin-600.css'; import '@fontsource/barlow-semi-condensed/latin-ext-600.css';
import './globals.css';
export const metadata: Metadata = { title: 'Miel Coffee Management', description: 'Miel Coffee adisyon, kasa ve işletme yönetimi', robots: { index: false, follow: false }, appleWebApp: { capable: true, title: 'Miel', statusBarStyle: 'black-translucent' }, icons: { icon: '/icon-192.png', apple: '/icon-192.png' } };
export const viewport: Viewport = { width: 'device-width', initialScale: 1, viewportFit: 'cover', themeColor: '#101010', interactiveWidget: 'resizes-content' };
export default function Root({ children }: { children: React.ReactNode }) { return <html lang="tr"><body>{children}</body></html>; }
