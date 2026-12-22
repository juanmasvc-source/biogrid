import { useAuth, type Profile } from '../auth/authContext';
import { AppHeader } from '../components/AppHeader';
import { OfferCard } from '../recycler/OfferCard';
import { PickupCard } from '../recycler/PickupCard';
import { QrPickupCard } from '../recycler/QrPickupCard';
import { ShiftCard } from '../recycler/ShiftCard';
import { useRecyclerWork } from '../recycler/useRecyclerWork';
import { useShift } from '../recycler/useShift';

export function RecyclerPage() {
  const { state } = useAuth();
  if (state.status !== 'ready') return null;
  return <RecyclerHome profile={state.profile} />;
}

function RecyclerHome({ profile }: { profile: Profile }) {
  const shift = useShift(profile.id, profile.on_shift);
  const { offer, pickups, failed, notice, answering, answer, collecting, collect, refresh } =
    useRecyclerWork(profile.id, shift.onShift);

  return (
    <>
      <AppHeader />
      <main className="container">
        <h1>Tus recolecciones</h1>
        <p className="subtitle">Hola, {profile.display_name}</p>

        {failed && (
          <div role="alert" className="notice err">
            <p>No pudimos actualizar tus recolecciones. Revisa tu conexión.</p>
            <button type="button" className="btn btn-outline" onClick={() => void refresh()}>
              Volver a intentar
            </button>
          </div>
        )}

        {offer && (
          <OfferCard
            key={offer.offer_id}
            offer={offer}
            busy={answering}
            onAnswer={(action) => void answer(offer.offer_id, action)}
          />
        )}

        <div role="status">
          {notice && <p className={`notice ${notice.tone}`}>{notice.text}</p>}
        </div>

        {pickups.map((pickup, index) => (
          <PickupCard key={`${pickup.bin_label}-${index}`} pickup={pickup} />
        ))}

        {/* Only with an accepted pickup: the server matches the QR to it. */}
        {pickups.length > 0 && <QrPickupCard busy={collecting} onCollect={collect} />}

        <ShiftCard shift={shift} />

        {shift.onShift && shift.location === 'shared' && !offer && !failed && (
          <p className="hint">Esperando una nueva recolección…</p>
        )}
      </main>
    </>
  );
}
