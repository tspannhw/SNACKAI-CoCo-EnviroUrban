import React from 'react';

function getAQIFromPM25(pm25) {
  if (pm25 <= 12) return { aqi: Math.round((50 / 12) * pm25), level: 'Good', color: '#22c55e' };
  if (pm25 <= 35.4) return { aqi: Math.round(50 + ((100 - 51) / (35.4 - 12.1)) * (pm25 - 12.1)), level: 'Moderate', color: '#eab308' };
  if (pm25 <= 55.4) return { aqi: Math.round(100 + ((150 - 101) / (55.4 - 35.5)) * (pm25 - 35.5)), level: 'Unhealthy (Sensitive)', color: '#f97316' };
  if (pm25 <= 150.4) return { aqi: Math.round(150 + ((200 - 151) / (150.4 - 55.5)) * (pm25 - 55.5)), level: 'Unhealthy', color: '#ef4444' };
  if (pm25 <= 250.4) return { aqi: Math.round(200 + ((300 - 201) / (250.4 - 150.5)) * (pm25 - 150.5)), level: 'Very Unhealthy', color: '#7c3aed' };
  return { aqi: Math.round(300 + ((500 - 301) / (500.4 - 250.5)) * (pm25 - 250.5)), level: 'Hazardous', color: '#991b1b' };
}

export default function AQIGauge({ pm25 = 0 }) {
  const { aqi, level, color } = getAQIFromPM25(pm25);
  const rotation = Math.min((aqi / 500) * 180, 180);

  return (
    <div className="bg-white rounded-lg border border-gray-200 p-4 flex flex-col items-center">
      <h3 className="text-sm font-medium text-gray-600 mb-3">Air Quality Index</h3>

      <div className="relative w-40 h-20 overflow-hidden">
        <svg viewBox="0 0 200 100" className="w-full h-full">
          <path d="M 10 95 A 85 85 0 0 1 190 95" fill="none" stroke="#e5e7eb" strokeWidth="14" strokeLinecap="round" />
          <path d="M 10 95 A 85 85 0 0 1 190 95" fill="none" stroke="url(#aqiGradient)" strokeWidth="14" strokeLinecap="round"
            strokeDasharray={`${(rotation / 180) * 267} 267`} />
          <defs>
            <linearGradient id="aqiGradient" x1="0%" y1="0%" x2="100%" y2="0%">
              <stop offset="0%" stopColor="#22c55e" />
              <stop offset="25%" stopColor="#eab308" />
              <stop offset="50%" stopColor="#f97316" />
              <stop offset="75%" stopColor="#ef4444" />
              <stop offset="100%" stopColor="#7c3aed" />
            </linearGradient>
          </defs>
        </svg>
      </div>

      <div className="text-center mt-2">
        <div className="text-3xl font-bold" style={{ color }}>{aqi}</div>
        <div className="text-sm font-medium" style={{ color }}>{level}</div>
        <div className="text-xs text-gray-400 mt-1">PM2.5: {pm25} ug/m3</div>
      </div>
    </div>
  );
}
