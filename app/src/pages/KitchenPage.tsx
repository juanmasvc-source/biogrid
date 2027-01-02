import { useAuth } from '../auth/authContext';
import { AppHeader } from '../components/AppHeader';
import { MessageScreen } from '../components/MessageScreen';
import { OutboxNotice } from '../components/OutboxNotice';
import { BinCard } from '../kitchen/BinCard';
import { sendBinChange } from '../kitchen/kitchenApi';
import { useKitchenBins } from '../kitchen/useKitchenBins';
import { pendingBinChange, type OutboxEntry, type SendResult } from '../lib/outbox';
import { useOutbox } from '../lib/useOutbox';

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
  const { bins, failed, refresh, applySaved } = useKitchenBins(orgId);
  const outbox = useOutbox(userId, {
    send,
    onSettled: (entry, result) => {
      if (entry.kind === 'bin' && result.kind === 'done' && result.version) {
        applySaved(entry, result.version);
      } else void refresh();
    },
  });

  return (
    <>
      <AppHeader />
      <main className="container">
        <h1>Tus contenedores</h1>
        <p className="subtitle">Hola, {displayName}</p>

        <OutboxNotice {...outbox} onDismiss={outbox.remove} />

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
        {bins?.map((bin) => {
          const change = pendingBinChange(outbox.entries, bin.id);
          return (
            <BinCard
              key={bin.id}
              bin={bin}
              change={change}
              sending={outbox.firstTry && outbox.sendingId === change?.id}
              userId={userId}
              onChange={(fillLevel, clean) =>
                outbox.add({
                  kind: 'bin',
                  id: crypto.randomUUID(),
                  binId: bin.id,
                  binLabel: bin.label,
                  fillLevel,
                  clean,
                  baseVersion: bin.updated_at,
                  baseRequestId: bin.request?.id ?? null,
                  savedAt: Date.now(),
                  attempted: false,
                })
              }
              onChanged={refresh}
            />
          );
        })}
      </main>
    </>
  );
}

/** A kitchen's queue only holds bin changes. */
async function send(entry: OutboxEntry): Promise<SendResult> {
  return entry.kind === 'bin'
    ? sendBinChange(entry)
    : { kind: 'failed', reason: 'refused' };
}
