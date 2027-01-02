import type { UnattendedPickup } from './unattendedApi';
import { attemptsLabel, formatRequestedAt } from './unattendedRules';

/** Bins that no recycler could collect, for the team to solve by hand. */
export function UnattendedPickups({
  pickups,
  failed,
}: {
  pickups: UnattendedPickup[] | null;
  failed: boolean;
}) {
  const now = new Date();
  return (
    <>
      <h2>Recogidas sin atender</h2>
      {failed && (
        <p role="alert" className="notice err">
          No pudimos actualizar las recogidas sin atender
          {pickups ? '; mostramos los últimos datos.' : '. Lo intentamos de nuevo en unos segundos.'}
        </p>
      )}
      {pickups === null && !failed && <p className="hint">Cargando recogidas…</p>}
      {pickups?.length === 0 && <p className="hint">No hay recogidas sin atender.</p>}
      {pickups && pickups.length > 0 && (
        <section className="card" aria-label="Recogidas sin atender">
          <p className="hint">
            Ninguna recicladora pudo recogerlas. Salen de la lista cuando la cocina vuelve a pedir o
            marca el contenedor como vacío.
          </p>
          <dl className="facts">
            {pickups.map((pickup) => (
              <div key={pickup.request_id}>
                <dt>
                  {pickup.organization_name} · {pickup.bin_label}
                </dt>
                <dd>
                  Pedida: {formatRequestedAt(pickup.requested_at, now)} ·{' '}
                  {attemptsLabel(pickup.attempts)}
                </dd>
              </div>
            ))}
          </dl>
        </section>
      )}
    </>
  );
}
