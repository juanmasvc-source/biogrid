import { serverNow } from '../lib/serverClock';
import { isOfferPushReady } from '../push/push';
import type { PendingOffer } from './recyclerApi';

/** The chime and the vibration both end well before the next repetition. */
export const REPEAT_MS = 3_000;
const VIBRATION_MS = [700, 200, 700];

/** One rising arpeggio (G5, B5, D6, G6); the last note rings longer. */
const NOTES = [
  { at: 0, hz: 783.99, seconds: 0.5 },
  { at: 0.13, hz: 987.77, seconds: 0.5 },
  { at: 0.26, hz: 1174.66, seconds: 0.5 },
  { at: 0.39, hz: 1567.98, seconds: 1.1 },
] as const;
/** Soft overtones make each note sound like a bell instead of a flat beep. */
const PARTIALS = [
  { ratio: 1, level: 1 },
  { ratio: 2, level: 0.3 },
  { ratio: 3, level: 0.1 },
] as const;
/** As loud as possible without distortion when the notes overlap. */
const NOTE_LEVEL = 0.7;
const ATTACK_SECONDS = 0.012;
const SILENCE = 0.0001;

type Timer = ReturnType<typeof setTimeout>;

let audio: AudioContext | null = null;
let playing: OscillatorNode[] = [];
let ringing: {
  offerId: string;
  deadline: number;
  /** The last ring could not be heard or felt in full. */
  muted: boolean;
  /** Arrived with the app hidden, where the Android notification rings (ADR-0008). */
  quiet: boolean;
  repeat: Timer;
  expiry: Timer;
} | null = null;
/** The recycler already reacted to this offer, so it must not ring again. */
let silencedOffer: string | null = null;
const listeners = new Set<() => void>();

/**
 * Prepares the sound. Browsers only allow audio after a tap, so this must be
 * called inside a click handler (turning the shift on), before any await.
 */
export function enableOfferAlert(): void {
  try {
    if (typeof AudioContext !== 'undefined') {
      if (!audio) {
        audio = new AudioContext();
        audio.onstatechange = alertStateChanged;
      }
      if (audio.state !== 'running') audio.resume().then(alertStateChanged, () => {});
    }
  } catch {
    // Without sound the offer is still shown (and may vibrate).
  }
  alertStateChanged();
}

/** True while the browser still waits for a tap to allow the sound or the vibration. */
export function isAlertBlocked(): boolean {
  const sound = typeof AudioContext !== 'undefined' && audio?.state !== 'running';
  const vibration =
    typeof navigator !== 'undefined' &&
    'vibrate' in navigator &&
    navigator.userActivation?.hasBeenActive === false;
  return sound || vibration;
}

/** Calls `listener` when `isAlertBlocked` may have changed. Returns a stop function. */
export function subscribeAlertBlocked(listener: () => void): () => void {
  listeners.add(listener);
  return () => void listeners.delete(listener);
}

/**
 * Rings while `offer` is open, and stops when it is null, expired, or replaced.
 * Safe to call on every refresh: the same offer never starts a second chime.
 */
export function syncOfferAlert(
  offer: Pick<PendingOffer, 'offer_id' | 'expires_at'> | null,
): void {
  if (offer && offer.offer_id === ringing?.offerId) return;
  stopOfferAlert();
  if (!offer || offer.offer_id === silencedOffer) return;

  const msLeft = Date.parse(offer.expires_at) - serverNow();
  if (!(msLeft > 0)) return;
  ringing = {
    offerId: offer.offer_id,
    deadline: Date.now() + msLeft,
    muted: false,
    quiet: isHidden() && isOfferPushReady(),
    repeat: startRepeating(),
    expiry: setTimeout(stopOfferAlert, msLeft),
  };
  ring();
}

/** Stops now and keeps this offer quiet, even if it stays open (failed answer). */
export function silenceOfferAlert(): void {
  if (ringing) silencedOffer = ringing.offerId;
  stopOfferAlert();
}

/** Stops the repetition, the chime being played, and the vibration at once. */
export function stopOfferAlert(): void {
  if (!ringing) return;
  clearInterval(ringing.repeat);
  clearTimeout(ringing.expiry);
  ringing = null;
  stopChime();
  vibrate(0);
}

function startRepeating(): Timer {
  return setInterval(() => {
    // Browsers delay timers in the background: never ring after the deadline.
    if (!ringing || Date.now() >= ringing.deadline) stopOfferAlert();
    else ring();
  }, REPEAT_MS);
}

/** An offer that rang muted rings again at once, and repeats counting from now. */
function alertStateChanged(): void {
  if (ringing?.muted && !isAlertBlocked() && Date.now() < ringing.deadline) {
    clearInterval(ringing.repeat);
    ringing.repeat = startRepeating();
    ring();
  }
  listeners.forEach((listener) => listener());
}

function isHidden(): boolean {
  return typeof document !== 'undefined' && document.visibilityState === 'hidden';
}

/** Never throws: the offer card matters more. */
function ring(): void {
  if (ringing?.quiet) {
    if (isHidden()) return;
    ringing.quiet = false;
  }
  if (ringing) ringing.muted = isAlertBlocked();
  vibrate(VIBRATION_MS);
  stopChime();
  try {
    // A suspended context would play the notes late, when it is resumed.
    if (!audio || audio.state !== 'running') return;
    for (const note of NOTES) {
      const start = audio.currentTime + note.at;
      const end = start + note.seconds;
      for (const { ratio, level } of PARTIALS) {
        const tone = audio.createOscillator();
        const volume = audio.createGain();
        tone.frequency.value = note.hz * ratio;
        volume.gain.setValueAtTime(SILENCE, start);
        volume.gain.exponentialRampToValueAtTime(NOTE_LEVEL * level, start + ATTACK_SECONDS);
        volume.gain.exponentialRampToValueAtTime(SILENCE, end);
        tone.connect(volume).connect(audio.destination);
        tone.start(start);
        tone.stop(end);
        playing.push(tone);
      }
    }
  } catch {
    // Without sound the offer is still shown.
  }
}

function stopChime(): void {
  for (const tone of playing) {
    try {
      tone.stop();
      tone.disconnect();
    } catch {
      // Already ended.
    }
  }
  playing = [];
}

function vibrate(pattern: number | number[]): void {
  try {
    // iPhones do not support vibration.
    if (typeof navigator !== 'undefined' && 'vibrate' in navigator) navigator.vibrate(pattern);
  } catch {
    // Ignored, as above.
  }
}
