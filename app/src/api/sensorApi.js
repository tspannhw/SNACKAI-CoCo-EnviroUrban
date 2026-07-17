const API_BASE = import.meta.env.VITE_API_URL || '/api';

async function request(path) {
  const res = await fetch(`${API_BASE}${path}`);
  if (!res.ok) {
    throw new Error(`API error ${res.status}: ${res.statusText}`);
  }
  return res.json();
}

export async function fetchLatestReadings() {
  return await request('/sensors/latest');
}

export async function fetchHistoricalData(hours = 24) {
  return await request(`/sensors/history?hours=${hours}`);
}

export async function fetchDevices() {
  return await request('/devices');
}
