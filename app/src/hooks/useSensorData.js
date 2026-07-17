import { useState, useEffect, useCallback } from 'react';
import { fetchLatestReadings, fetchHistoricalData, fetchDevices } from '../api/sensorApi';

export function useSensorData(refreshInterval = 30000) {
  const [latestReadings, setLatestReadings] = useState([]);
  const [historicalData, setHistoricalData] = useState([]);
  const [devices, setDevices] = useState([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState(null);

  const loadData = useCallback(async () => {
    try {
      const [latest, history, deviceList] = await Promise.all([
        fetchLatestReadings(),
        fetchHistoricalData(),
        fetchDevices(),
      ]);
      setLatestReadings(latest);
      setHistoricalData(history);
      setDevices(deviceList);
      setError(null);
    } catch (err) {
      setError(
        `Cannot load live data from Snowflake API (http://localhost:${import.meta.env.VITE_API_PORT || '8080'}). ` +
        `Start the API server: ./manage.sh start api — ${err.message}`
      );
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    loadData();
    const interval = setInterval(loadData, refreshInterval);
    return () => clearInterval(interval);
  }, [loadData, refreshInterval]);

  return { latestReadings, historicalData, devices, loading, error, refresh: loadData };
}
