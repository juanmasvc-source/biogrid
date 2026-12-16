import { useAuth } from '../auth/authContext';
import { AppHeader } from '../components/AppHeader';
import { MessageScreen } from '../components/MessageScreen';
import { BinCard } from '../kitchen/BinCard';
import { useKitchenBins } from '../kitchen/useKitchenBins';

export function KitchenPage() {
  const { state } = useAuth();
  if (state.status !== 'ready') return null;

  const { id, org_id, display_name } = state.profile;
  if (!org_id) {
    return (
      <MessageScreen title="Cocina">
        Tu cuenta aún no está vinculada a una cocina. Contacta al administrador.
      </MessageScreen>
    );
  }
  return <KitchenBins userId={id} orgId={org_id} displayName={display_name} />;
}

interface KitchenBinsProps {
  userId: string;
  orgId: string;
  displayName: string;
}

function KitchenBins({ userId, orgId, displayName }: KitchenBinsProps) {
  const { bins, failed, refresh } = useKitchenBins(orgId);

  return (
    <>
      <AppHeader />
      <main className="container">
        <h1>Tus contenedores</h1>
        <p className="subtitle">Hola, {displayName}</p>

        {failed && (
          <div role="alert" className="notice err">
            <p>
              No pudimos actualizar la información. Revisa tu conexión
              {bins ? '; mostramos los últimos datos.' : '.'}
            </p>
            <button type="button" className="btn btn-outline" onClick={() => void refresh()}>
              Volver a intentar
            </button>
          </div>
        )}

        {!bins && !failed && <p role="status">Cargando contenedores…</p>}
        {bins?.length === 0 && (
          <p>Tu cocina aún no tiene contenedores registrados. Contacta al administrador.</p>
        )}
        {bins?.map((bin) => (
          <BinCard key={bin.id} bin={bin} userId={userId} onChanged={refresh} />
        ))}
      </main>
    </>
  );
}
