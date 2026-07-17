import { describe, it, expect } from 'vitest';
import { render, screen } from '@testing-library/react';
import React from 'react';
import SensorCard from '../components/SensorCard';
import AQIGauge from '../components/AQIGauge';
import DeviceList from '../components/DeviceList';
import App from '../App';

describe('SensorCard', () => {
  it('renders label and value', () => {
    render(<SensorCard label="Temperature" value={22.4} unit="C" color="orange" />);
    expect(screen.getByText('Temperature')).toBeInTheDocument();
    expect(screen.getByText(/22\.4/)).toBeInTheDocument();
  });

  it('renders -- when value is null', () => {
    render(<SensorCard label="PM2.5" value={null} unit="ug/m3" color="red" />);
    expect(screen.getByText('--')).toBeInTheDocument();
  });
});

describe('AQIGauge', () => {
  it('renders Good for low PM2.5', () => {
    render(<AQIGauge pm25={5} />);
    expect(screen.getByText('Good')).toBeInTheDocument();
  });

  it('renders Unhealthy for high PM2.5', () => {
    render(<AQIGauge pm25={100} />);
    expect(screen.getByText(/Unhealthy/)).toBeInTheDocument();
  });
});

describe('DeviceList', () => {
  it('renders empty state when no devices', () => {
    render(<DeviceList devices={[]} />);
    expect(screen.getByText('No devices found')).toBeInTheDocument();
  });

  it('renders device rows', () => {
    const devices = [
      { nickname: 'test-device', model: 'urban', uid: 'abc123', last_seen: new Date().toISOString(), reading_count: 100 },
    ];
    render(<DeviceList devices={devices} />);
    expect(screen.getByText('test-device')).toBeInTheDocument();
    expect(screen.getByText('urban')).toBeInTheDocument();
  });
});

describe('App', () => {
  it('renders without crashing', () => {
    render(<App />);
    expect(screen.getByText('EnviroUrban')).toBeInTheDocument();
  });
});
