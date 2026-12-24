import { BrowserRouter, Navigate, Route, Routes } from 'react-router';
import { AuthProvider } from './auth/AuthProvider';
import { RouteGuard } from './auth/RouteGuard';
import { UpdateNotice } from './components/UpdateNotice';
import { ConnectionPage } from './pages/ConnectionPage';
import { KitchenPage } from './pages/KitchenPage';
import { LoginPage } from './pages/LoginPage';
import { PlantPage } from './pages/PlantPage';
import { RecyclerPage } from './pages/RecyclerPage';

export function App() {
  return (
    <AuthProvider>
      <UpdateNotice />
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
                <RecyclerPage />
              </RouteGuard>
            }
          />
          <Route
            path="/planta"
            element={
              <RouteGuard role="plant">
                <PlantPage />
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
