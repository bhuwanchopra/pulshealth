import Refresh from './refresh';

export const dynamic = 'force-dynamic';

const sample = {
  steps: [{ date: '2026-09-13', value: 6521 }, { date: '2026-09-14', value: 7240 }],
  nights: [{ date: '2026-09-14', asleepMinutes: 428 }],
};

async function loadData() {
  const base = process.env.PULS_API_BASE_URL;
  const token = process.env.PULS_API_TOKEN;
  if (!base && !token) return { ...sample, sampleMode: true };
  if (!base || !token) throw new Error('Set both PulsHealth API environment variables.');

  const end = Date.now();
  const range = { start: String(end - 7 * 86400000), end: String(end) };
  async function read(path, params) {
    const url = new URL(path, base);
    url.search = new URLSearchParams({ ...range, ...params }).toString();
    const result = await fetch(url, {
      headers: { Authorization: `Bearer ${token}` },
      cache: 'no-store',
      redirect: 'error',
      signal: AbortSignal.timeout(15000),
    });
    if (!result.ok) throw new Error(`PulsHealth API returned HTTP ${result.status}`);
    return result.json();
  }

  const [daily, sleep] = await Promise.all([
    read('/v1/metrics/daily', { types: 'HKQuantityTypeIdentifierStepCount' }),
    read('/v1/sleep/daily', {}),
  ]);
  return { steps: daily.metrics[0]?.days ?? [], nights: sleep.nights, sampleMode: false };
}

export default async function HealthPage() {
  const { steps, nights, sampleMode } = await loadData();
  return <main>
    <h1>Steps and sleep</h1>
    <p>{sampleMode ? 'Synthetic sample data' : 'Synced records from the past seven days'}</p>
    <h2>Daily steps</h2>
    {steps.length ? <ul>{steps.map(row => <li key={row.date}>{row.date} · {row.value ?? 'Missing'} steps</li>)}</ul> : <p>No step records in this range.</p>}
    <h2>Recorded sleep sessions</h2>
    {nights.length ? <ul>{nights.map(row => <li key={row.start ?? row.date}>{row.date} · {Math.round(row.asleepMinutes)} minutes asleep</li>)}</ul> : <p>No sleep sessions in this range.</p>}
    {!sampleMode && <Refresh />}
  </main>;
}
