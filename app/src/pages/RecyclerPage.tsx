import { lazy, Suspense, useState } from 'react';
import { useAuth, type Profile } from '../auth/authContext';
import { AppHeader } from '../components/AppHeader';
import { isNativeApp } from '../lib/platform';
import { AlertUnlock } from '../recycler/AlertUnlock';
import { LeavePickupCard } from '../recycler/LeavePickupCard';
import { leaveShift, type LeaveAction, type LeaveChoice } from '../recycler/leaveShift';
import { silenceOfferAlert } from '../recycler/offerAlert';
import { OfferCard } from '../recycler/OfferCard';
import { PickupCard } from '../recycler/PickupCard';
import { QrPickupCard } from '../recycler/QrPickupCard';
import { ShiftCard } from '../recycler/ShiftCard';
import { useRecyclerWork } from '../recycler/useRecyclerWork';
import { useShift } from '../recycler/useShift';

/** Temporary (ADR-0007); the web build does not carry it. */
const DiagnosticsCard = isNativeApp
  ? lazy(() => import('../recycler/DiagnosticsCard'))
  : null;

export function RecyclerPage() {
  const { state } = useAuth();
  if (state.status !== 'ready') return null;
  return <RecyclerHome profile={state.profile} />;
}

function RecyclerHome({ profile }: { profile: Profile }) {
  const { signOut } = useAuth();
  const shift = useShift(profile.id, profile.on_shift);
  const work = useRecyclerWork(profile.id, shift.onShift);
  const { offer, pickups, failed, notice } = work;

  /** Set while asking what to do with the accepted pickup before leaving. */
  const [leaving, setLeaving] = useState<{ action: LeaveAction; requestId: string } | null>(
    null,
  );
  const [leaveBusy, setLeaveBusy] = useState(false);
  const [leaveError, setLeaveError] = useState<string | null>(null);
  // The question goes away with its pickup (collected or overdue meanwhile).
  const leavingPickup = leaving && pickups.find((p) => p.request_id === leaving.requestId);

  /** True when there is no accepted pickup, so there is nothing to ask. */
  async function canLeave(action: LeaveAction): Promise<boolean> {
    // At the tap (shift off or sign out), without waiting for the server.
    silenceOfferAlert();
    const pickup = await work.checkPickup();
    if (!pickup) return true;
    setLeaveError(null);
    setLeaving({ action, requestId: pickup.request_id });
    return false;
  }

  async function endShift() {
    if (await canLeave('end_shift')) await shift.changeShift(false);
  }

  async function leave(choice: LeaveChoice) {
    if (!leaving) return;
    setLeaveBusy(true);
    setLeaveError(null);
    const error = await leaveShift(leaving.action, choice, shift.onShift, {
      endShift: () => shift.changeShift(false),
      release: () => work.release(leaving.requestId),
      signOut,
    });
    setLeaveError(error);
    if (error === null) setLeaving(null);
    setLeaveBusy(false);
  }

  return (
    <>
      <AppHeader confirmSignOut={() => canLeave('sign_out')} />
      <main className="container">
        <h1>Tus recolecciones</h1>
        <p className="subtitle">Hola, {profile.display_name}</p>

        <AlertUnlock onShift={shift.onShift} />

        {leaving && leavingPickup && (
          <LeavePickupCard
            key={leaving.action}
            action={leaving.action}
            deadline={leavingPickup.pickup_deadline}
            busy={leaveBusy}
            error={leaveError}
            onChoose={(choice) => void leave(choice)}
            onCancel={() => setLeaving(null)}
          />
        )}

        {failed && (
          <div role="alert" className="notice err">
            <p>No pudimos actualizar tus recolecciones. Revisa tu conexión.</p>
            <button type="button" className="btn btn-outline" onClick={() => void work.refresh()}>
              Volver a intentar
            </button>
          </div>
        )}

        {offer && (
          <OfferCard
            key={offer.offer_id}
            offer={offer}
            waiting={work.waiting}
            busy={work.answering}
            onAnswer={(action) => void work.answer(offer.offer_id, action)}
          />
        )}

        <div role="status">
          {notice && <p className={`notice ${notice.tone}`}>{notice.text}</p>}
        </div>

        {pickups.map((pickup) => (
          <PickupCard
            key={pickup.request_id}
            pickup={pickup}
            busy={work.releasing || work.collecting}
            onRelease={() => void work.release(pickup.request_id)}
          />
        ))}

        {/* Only with an accepted pickup, on or off shift: the server matches the QR to it. */}
        {pickups.length > 0 && (
          <QrPickupCard busy={work.collecting || work.releasing} onCollect={work.collect} />
        )}

        <ShiftCard shift={shift} onEndShift={() => void endShift()} />

        {shift.onShift &&
          (shift.location === 'shared' || shift.location === 'foreground_only') &&
          !offer &&
          !failed && (
          <p className="hint">
            {pickups.length > 0
              ? 'Recibirás nuevas ofertas cuando termines esta recolección.'
              : 'Esperando una nueva recolección…'}
          </p>
        )}

        {DiagnosticsCard && (
          <Suspense fallback={null}>
            <DiagnosticsCard />
          </Suspense>
        )}
      </main>
    </>
  );
}
