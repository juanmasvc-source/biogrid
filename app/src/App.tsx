import { BrowserRouter, Navigate, Route, Routes } from 'react-router';
import { AuthProvider } from './auth/AuthProvider';
import { RouteGuard } from './auth/RouteGuard';
import { MessageScreen } from './components/MessageScreen';
import { ConnectionPage } from './pages/ConnectionPage';
import { KitchenPage } from './pages/KitchenPage';
import { LoginPage } from './pages/LoginPage';

export function App() {
  return (
    <AuthProvider>
      <BrowserRouter>
        <Routes>
          <Route path="/" element={<RouteGuard />} />
          <Route path="/login" element={<LoginPage />} />
          <Route
            path="/cocina"
            element={
              <RouteGuard role="kitchen">
                <KitchenPage />
              </RouteGuard>
            }
          />
          <Route
            path="/recicladora"
            element={
              <RouteGuard role="recycler">
                <MessageScreen title="Recicladora" />
              </RouteGuard>
            }
          />
          <Route
            path="/planta"
            element={
              <RouteGuard role="plant">
                <MessageScreen title="Planta" />
              </RouteGuard>
            }
          />
          {/* Maintainer diagnostics: shows only whether the variables are set. */}
          <Route path="/conexion" element={<ConnectionPage />} />
          <Route path="*" element={<Navigate to="/" replace />} />
        </Routes>
      </BrowserRouter>
    </AuthProvider>
  );
}
