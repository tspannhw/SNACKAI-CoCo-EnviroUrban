import React from 'react';

function statusBadge(lastSeen) {
  if (!lastSeen) return { text: 'Unknown', cls: 'bg-gray-100 text-gray-600' };
  const ageMs = Date.now() - new Date(lastSeen).getTime();
  if (ageMs < 5 * 60 * 1000) return { text: 'Online', cls: 'bg-green-100 text-green-700' };
  if (ageMs < 30 * 60 * 1000) return { text: 'Idle', cls: 'bg-yellow-100 text-yellow-700' };
  return { text: 'Offline', cls: 'bg-red-100 text-red-700' };
}

export default function DeviceList({ devices = [] }) {
  return (
    <div className="space-y-4">
      <div className="flex items-center justify-between">
        <h2 className="text-lg font-semibold text-gray-800">Devices</h2>
        <span className="text-sm text-gray-500">{devices.length} registered</span>
      </div>

      {devices.length === 0 ? (
        <div className="text-center py-12 text-gray-500">
          <p className="text-lg font-medium">No devices found</p>
          <p className="text-sm mt-1">Devices will appear here once they start reporting data.</p>
        </div>
      ) : (
        <div className="bg-white rounded-lg border border-gray-200 overflow-hidden">
          <table className="w-full text-sm">
            <thead className="bg-gray-50 border-b border-gray-200">
              <tr>
                <th className="text-left px-4 py-3 font-medium text-gray-600">Nickname</th>
                <th className="text-left px-4 py-3 font-medium text-gray-600">Model</th>
                <th className="text-left px-4 py-3 font-medium text-gray-600">UID</th>
                <th className="text-left px-4 py-3 font-medium text-gray-600">Status</th>
                <th className="text-left px-4 py-3 font-medium text-gray-600">Last Seen</th>
                <th className="text-right px-4 py-3 font-medium text-gray-600">Readings</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-gray-100">
              {devices.map((device) => {
                const badge = statusBadge(device.last_seen);
                return (
                  <tr key={device.uid} className="hover:bg-gray-50">
                    <td className="px-4 py-3 font-medium text-gray-900">{device.nickname}</td>
                    <td className="px-4 py-3">
                      <span className="px-2 py-0.5 rounded-full text-xs bg-enviro-100 text-enviro-700">
                        {device.model}
                      </span>
                    </td>
                    <td className="px-4 py-3 text-gray-500 font-mono text-xs">{device.uid}</td>
                    <td className="px-4 py-3">
                      <span className={`px-2 py-0.5 rounded-full text-xs font-medium ${badge.cls}`}>
                        {badge.text}
                      </span>
                    </td>
                    <td className="px-4 py-3 text-gray-500">
                      {device.last_seen ? new Date(device.last_seen).toLocaleString() : 'Never'}
                    </td>
                    <td className="px-4 py-3 text-right text-gray-700">
                      {device.reading_count?.toLocaleString() || 0}
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      )}
    </div>
  );
}
