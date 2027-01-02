/** Asked before signing out while something is still waiting to be sent. */
export function SignOutWarning({
  count,
  busy,
  onSignOut,
  onCancel,
}: {
  count: number;
  busy: boolean;
  onSignOut: () => void;
  onCancel: () => void;
}) {
  return (
    <section role="alert" className="notice warn notice-bar">
      <p>
        <strong>
          {count === 1 ? 'Tienes 1 envío pendiente.' : `Tienes ${count} envíos pendientes.`}
        </strong>{' '}
        Si cierras sesión, no se enviará hasta que vuelvas a ingresar con tu cuenta en este
        equipo, y puede llegar tarde.
      </p>
      <div className="offer-actions">
        <button type="button" className="btn btn-block" disabled={busy} onClick={onCancel}>
          No cerrar sesión
        </button>
        <button
          type="button"
          className="btn btn-block btn-outline"
          disabled={busy}
          onClick={onSignOut}
        >
          Cerrar sesión de todos modos
        </button>
      </div>
    </section>
  );
}
