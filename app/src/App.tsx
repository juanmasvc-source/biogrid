import { BrowserRouter, Navigate, Route, Routes } from 'react-router';
import { ConnectionPage } from './pages/ConnectionPage';

export function App() {
  return (
    <BrowserRouter>
      <Routes>
        <Route path="/" element={<ConnectionPage />} />
        <Route path="*" element={<Navigate to="/" replace />} />
      </Routes>
    </BrowserRouter>
  );
}
