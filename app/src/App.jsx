import React, { useState } from 'react';
import SensorCard from './components/SensorCard';
import HistoricalChart from './components/HistoricalChart';
import DeviceList from './components/DeviceList';
import AQIGauge from './components/AQIGauge';
import { useSensorData } from './hooks/useSensorData';

const VIEWS = { DASHBOARD: 'dashboard', HISTORY: 'history', DEVICES: 'devices' };

export default function App() {
  const [activeView, setActiveView] = useState(VIEWS.DASHBOARD);
  const { latestReadings, historicalData, devices, loading, error } = useSensorData();

  return (
    <div className="min-h-screen bg-gray-50">
      <header className="bg-white border-b border-gray-200 shadow-sm">
        <div className="max-w-7xl mx-auto px-4 py-4 flex items-center justify-between">
          <div className="flex items-center gap-3">
            <div className="w-8 h-8 bg-enviro-500 rounded-lg flex items-center justify-center">
              <span className="text-white font-bold text-sm">EU</span>
            </div>
            <h1 className="text-xl font-bold text-gray-900">EnviroUrban</h1>
            <span className="text-sm text-gray-500">IoT Environmental Monitoring</span>
          </div>
          <nav className="flex gap-1">
            {Object.entries(VIEWS).map(([key, value]) => (
              <button
                key={key}
                onClick={() => setActiveView(value)}
                className={`px-4 py-2 rounded-md text-sm font-medium transition-colors ${
                  activeView === value
                    ? 'bg-enviro-100 text-enviro-700'
                    : 'text-gray-600 hover:bg-gray-100'
                }`}
              >
                {value.charAt(0).toUpperCase() + value.slice(1)}
              </button>
            ))}
          </nav>
        </div>
      </header>

      <main className="max-w-7xl mx-auto px-4 py-6">
        {error && (
          <div className="mb-4 p-3 bg-red-50 border border-red-200 rounded-lg text-red-700 text-sm">
            {error}
          </div>
        )}

        {loading && (
          <div className="flex items-center justify-center py-12">
            <div className="animate-spin w-8 h-8 border-4 border-enviro-500 border-t-transparent rounded-full" />
          </div>
        )}

        {!loading && activeView === VIEWS.DASHBOARD && (
          <DashboardView latestReadings={latestReadings} />
        )}
        {!loading && activeView === VIEWS.HISTORY && (
          <HistoricalChart data={historicalData} />
        )}
        {!loading && activeView === VIEWS.DEVICES && (
          <DeviceList devices={devices} />
        )}
      </main>
    </div>
  );
}

function DashboardView({ latestReadings }) {
  const urbanReading = latestReadings.find((r) => r.model === 'urban') || latestReadings[0];

  return (
    <div className="space-y-6">
      {urbanReading && (
        <div className="grid grid-cols-1 md:grid-cols-3 gap-4">
          <div className="md:col-span-2 grid grid-cols-2 sm:grid-cols-3 gap-4">
            <SensorCard label="Temperature" value={urbanReading.temperature} unit="C" color="orange" />
            <SensorCard label="Humidity" value={urbanReading.humidity} unit="%" color="blue" />
            <SensorCard label="Pressure" value={urbanReading.pressure} unit="hPa" color="purple" />
            <SensorCard label="PM2.5" value={urbanReading.pm2_5} unit="ug/m3" color="red" />
            <SensorCard label="PM10" value={urbanReading.pm10} unit="ug/m3" color="amber" />
            <SensorCard label="Noise" value={urbanReading.noise} unit="dB" color="teal" />
          </div>
          <div>
            <AQIGauge pm25={urbanReading.pm2_5 || 0} />
          </div>
        </div>
      )}

      {latestReadings.length === 0 && (
        <div className="text-center py-12 text-gray-500">
          <p className="text-lg font-medium">No sensor data available</p>
          <p className="text-sm mt-1">Waiting for devices to report...</p>
        </div>
      )}

      {latestReadings.length > 1 && (
        <div>
          <h2 className="text-lg font-semibold text-gray-800 mb-3">All Devices</h2>
          <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-4">
            {latestReadings.map((reading) => (
              <div key={reading.nickname} className="bg-white rounded-lg border border-gray-200 p-4">
                <div className="flex items-center justify-between mb-2">
                  <span className="font-medium text-gray-900">{reading.nickname}</span>
                  <span className="text-xs px-2 py-0.5 bg-enviro-100 text-enviro-700 rounded-full">
                    {reading.model}
                  </span>
                </div>
                <div className="text-sm text-gray-500">
                  {reading.temperature != null && <span>{reading.temperature.toFixed(1)}C </span>}
                  {reading.humidity != null && <span>{reading.humidity.toFixed(0)}% </span>}
                  {reading.pm2_5 != null && <span>PM2.5: {reading.pm2_5}</span>}
                </div>
                <div className="text-xs text-gray-400 mt-1">
                  Last seen: {new Date(reading.reading_ts).toLocaleTimeString()}
                </div>
              </div>
            ))}
          </div>
        </div>
      )}
    </div>
  );
}
