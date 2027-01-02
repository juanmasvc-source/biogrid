import { useAuth } from '../auth/authContext';
import { AppHeader } from '../components/AppHeader';
import { BatchWeighCard } from '../plant/BatchWeighCard';
import type { PlantBatch } from '../plant/plantApi';
import { UnattendedPickups } from '../plant/UnattendedPickups';
import { usePlantBatches } from '../plant/usePlantBatches';
import { useUnattendedPickups } from '../plant/useUnattendedPickups';
import { formatKg, netOf } from '../plant/weighingRules';

const TIME = new Intl.DateTimeFormat('es-EC', { hour: '2-digit', minute: '2-digit' });

export function PlantPage() {
  const { state } = useAuth();
  if (state.status !== 'ready') return null;
  return <PlantHome displayName={state.profile.display_name} />;
}

function PlantHome({ displayName }: { displayName: string }) {
  const { batches, failed, notice, weighingId, weigh, refresh } = usePlantBatches();
  const unattended = useUnattendedPickups();

  return (
    <>
      <AppHeader />
      <main className="container">
        <h1>Recepción en planta</h1>
        <p className="subtitle">Hola, {displayName}</p>

        {failed && (
          <div role="alert" className="notice err">
            <p>No pudimos actualizar los lotes. Revisa tu conexión.</p>
            <button type="button" className="btn btn-outline" onClick={() => void refresh()}>
              Volver a intentar
            </button>
          </div>
        )}

        <div role="status">
          {notice && <p className={`notice ${notice.tone}`}>{notice.text}</p>}
        </div>

        <UnattendedPickups {...unattended} />

        <h2>En camino</h2>
        {batches === null && !failed && <p className="hint">Cargando lotes…</p>}
        {batches?.arriving.length === 0 && (
          <p className="hint">No hay lotes en camino. La lista se actualiza sola.</p>
        )}
        {batches?.arriving.map((batch) => (
          <BatchWeighCard
            key={batch.id}
            batch={batch}
            busy={weighingId === batch.id}
            disabled={weighingId !== null && weighingId !== batch.id}
            onWeigh={(grossKg, tareKg) => weigh(batch.id, grossKg, tareKg)}
          />
        ))}

        <h2>Pesados hoy</h2>
        {batches?.weighedToday.length === 0 && <p className="hint">Aún no hay pesajes hoy.</p>}
        {batches && batches.weighedToday.length > 0 && (
          <section className="card" aria-label="Pesados hoy">
            <dl className="facts">
              {batches.weighedToday.map((batch) => (
                <WeighedRow key={batch.id} batch={batch} />
              ))}
            </dl>
          </section>
        )}
      </main>
    </>
  );
}

function WeighedRow({ batch }: { batch: PlantBatch }) {
  const time = batch.arrived_at ? TIME.format(new Date(batch.arrived_at)) : '';
  return (
    <>
      <dt>
        {batch.bin_label ?? 'Contenedor sin etiqueta'}
        {time && ` · ${time}`}
      </dt>
      <dd>
        {batch.weight_kg === null ? '—' : `${formatKg(netOf(batch.weight_kg, batch.tare_kg))} neto`}
      </dd>
    </>
  );
}
