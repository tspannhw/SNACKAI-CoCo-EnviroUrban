import React from 'react';

const COLOR_MAP = {
  orange: { bg: 'bg-orange-50', text: 'text-orange-700', border: 'border-orange-200' },
  blue: { bg: 'bg-blue-50', text: 'text-blue-700', border: 'border-blue-200' },
  purple: { bg: 'bg-purple-50', text: 'text-purple-700', border: 'border-purple-200' },
  red: { bg: 'bg-red-50', text: 'text-red-700', border: 'border-red-200' },
  amber: { bg: 'bg-amber-50', text: 'text-amber-700', border: 'border-amber-200' },
  teal: { bg: 'bg-teal-50', text: 'text-teal-700', border: 'border-teal-200' },
  green: { bg: 'bg-green-50', text: 'text-green-700', border: 'border-green-200' },
};

export default function SensorCard({ label, value, unit, color = 'blue' }) {
  const scheme = COLOR_MAP[color] || COLOR_MAP.blue;
  const displayValue = value != null ? (typeof value === 'number' ? value.toFixed(1) : value) : '--';

  return (
    <div className={`rounded-lg border ${scheme.border} ${scheme.bg} p-4`}>
      <div className="text-sm font-medium text-gray-600 mb-1">{label}</div>
      <div className={`text-2xl font-bold ${scheme.text}`}>
        {displayValue}
        <span className="text-sm font-normal ml-1">{unit}</span>
      </div>
    </div>
  );
}
