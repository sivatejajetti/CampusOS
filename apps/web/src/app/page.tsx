import type { HealthResponse } from '@campusos/contracts';

const appInfo: HealthResponse = {
  status: 'ok',
  service: 'web',
  timestamp: new Date().toISOString(),
};

export default function HomePage() {
  return (
    <main className="flex min-h-screen flex-col items-center justify-center p-8">
      <div className="w-full max-w-md rounded-xl border border-neutral-200 bg-white p-8 shadow-sm">
        <h1 className="text-2xl font-semibold tracking-tight">CampusOS</h1>
        <p className="mt-2 text-sm text-neutral-600">
          Monorepo initialized. Web frontend and API workspace are ready for
          development.
        </p>
        <div className="mt-6 rounded-lg bg-neutral-100 p-4 font-mono text-xs text-neutral-700">
          <div>service: {appInfo.service}</div>
          <div>status: {appInfo.status}</div>
        </div>
      </div>
    </main>
  );
}
