import App from '@/screens/App';
export const dynamic = 'force-static';
export const generateStaticParams = () => [{ slug: [] as string[] }];
export default function Page() { return <App />; }
