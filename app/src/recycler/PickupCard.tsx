import type { ActivePickup } from './recyclerApi';

export function PickupCard({ pickup }: { pickup: ActivePickup }) {
  const { latitude, longitude } = pickup;

  function openMap() {
    // A plain link to the maps site or app: no embedded map and no API key.
    const url = `https://www.google.com/maps/search/?api=1&query=${latitude},${longitude}`;
    window.open(url, '_blank', 'noopener,noreferrer');
  }

  return (
    <section className="card">
      <h2>Recolección aceptada</h2>
      <dl className="facts">
        <dt>Contenedor</dt>
        <dd>{pickup.bin_label}</dd>
        <dt>Lugar</dt>
        <dd>{pickup.organization_name}</dd>
      </dl>
      {latitude === null || longitude === null ? (
        <p className="hint">Este contenedor no tiene una ubicación registrada.</p>
      ) : (
        <button type="button" className="btn btn-block" onClick={openMap}>
          Abrir en el mapa
        </button>
      )}
    </section>
  );
}
