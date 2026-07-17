import React, { useState } from 'react';
import {
  LineChart,
  Line,
  XAxis,
  YAxis,
  CartesianGrid,
  Tooltip,
  Legend,
  ResponsiveContainer,
} from 'recharts';

const METRICS = [
  { key: 'temperature', label: 'Temperature (C)', color: '#f97316' },
  { key: 'humidity', label: 'Humidity (%)', color: '#3b82f6' },
  { key: 'pressure', label: 'Pressure (hPa)', color: '#8b5cf6' },
  { key: 'pm2_5', label: 'PM2.5 (ug/m3)', color: '#ef4444' },
  { key: 'noise', label: 'Noise (dB)', color: '#14b8a6' },
];

const TIME_RANGES = [
  { label: '1H', hours: 1 },
  { label: '6H', hours: 6 },
  { label: '24H', hours: 24 },
  { label: '7D', hours: 168 },
];

export default function HistoricalChart({ data = [] }) {
  const [selectedMetrics, setSelectedMetrics] = useState(['temperature', 'humidity']);
  const [timeRange, setTimeRange] = useState(24);

  const cutoff = Date.now() - timeRange * 3600 * 1000;
  const filteredData = data.filter((d) => new Date(d.reading_ts).getTime() > cutoff);

  const toggleMetric = (key) => {
    setSelectedMetrics((prev) =>
      prev.includes(key) ? prev.filter((m) => m !== key) : [...prev, key]
    );
  };

  return (
    <div className="space-y-4">
      <div className="flex flex-wrap items-center justify-between gap-4">
        <h2 className="text-lg font-semibold text-gray-800">Historical Data</h2>
        <div className="flex gap-1">
          {TIME_RANGES.map((tr) => (
            <button
              key={tr.hours}
              onClick={() => setTimeRange(tr.hours)}
              className={`px-3 py-1 rounded text-sm font-medium ${
                timeRange === tr.hours
                  ? 'bg-enviro-500 text-white'
                  : 'bg-gray-100 text-gray-600 hover:bg-gray-200'
              }`}
            >
              {tr.label}
            </button>
          ))}
        </div>
      </div>

      <div className="flex flex-wrap gap-2">
        {METRICS.map((m) => (
          <button
            key={m.key}
            onClick={() => toggleMetric(m.key)}
            className={`px-3 py-1 rounded-full text-xs font-medium border transition-colors ${
              selectedMetrics.includes(m.key)
                ? 'border-transparent text-white'
                : 'border-gray-300 text-gray-600 bg-white'
            }`}
            style={selectedMetrics.includes(m.key) ? { backgroundColor: m.color } : {}}
          >
            {m.label}
          </button>
        ))}
      </div>

      <div className="bg-white rounded-lg border border-gray-200 p-4">
        {filteredData.length > 0 ? (
          <ResponsiveContainer width="100%" height={400}>
            <LineChart data={filteredData}>
              <CartesianGrid strokeDasharray="3 3" stroke="#f0f0f0" />
              <XAxis
                dataKey="reading_ts"
                tickFormatter={(ts) => new Date(ts).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}
                stroke="#9ca3af"
                fontSize={12}
              />
              <YAxis stroke="#9ca3af" fontSize={12} />
              <Tooltip
                labelFormatter={(ts) => new Date(ts).toLocaleString()}
                contentStyle={{ borderRadius: '8px', border: '1px solid #e5e7eb' }}
              />
              <Legend />
              {METRICS.filter((m) => selectedMetrics.includes(m.key)).map((m) => (
                <Line
                  key={m.key}
                  type="monotone"
                  dataKey={m.key}
                  stroke={m.color}
                  strokeWidth={2}
                  dot={false}
                  name={m.label}
                />
              ))}
            </LineChart>
          </ResponsiveContainer>
        ) : (
          <div className="flex items-center justify-center h-64 text-gray-400">
            No historical data available for the selected time range
          </div>
        )}
      </div>
    </div>
  );
}
