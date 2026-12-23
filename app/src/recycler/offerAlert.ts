/** Two short tones, repeated once: noticeable without being an alarm. */
const TONES = [
  { at: 0, hz: 880 },
  { at: 0.22, hz: 1175 },
  { at: 0.7, hz: 880 },
  { at: 0.92, hz: 1175 },
] as const;
const TONE_SECONDS = 0.18;
const VIBRATION_MS = [250, 100, 250, 250, 400];

let audio: AudioContext | null = null;

/**
 * Prepares the sound. Browsers only allow audio after a tap, so this must be
 * called inside a click handler (turning the shift on), before any await.
 */
export function enableOfferAlert(): void {
  try {
    if (typeof AudioContext === 'undefined') return;
    audio ??= new AudioContext();
    if (audio.state !== 'running') audio.resume().catch(() => {});
  } catch {
    // Without sound the offer is still shown (and may vibrate).
  }
}

/** Sound and vibration for a new offer. Never throws: the offer card matters more. */
export function playOfferAlert(): void {
  try {
    // iPhones do not support vibration.
    if (typeof navigator !== 'undefined' && 'vibrate' in navigator) {
      navigator.vibrate(VIBRATION_MS);
    }
  } catch {
    // Ignored, as above.
  }
  try {
    // A suspended context would play the tones late, when it is resumed.
    if (!audio || audio.state !== 'running') return;
    const start = audio.currentTime;
    for (const { at, hz } of TONES) {
      const tone = audio.createOscillator();
      const volume = audio.createGain();
      tone.frequency.value = hz;
      volume.gain.setValueAtTime(0.0001, start + at);
      volume.gain.exponentialRampToValueAtTime(0.4, start + at + 0.02);
      volume.gain.exponentialRampToValueAtTime(0.0001, start + at + TONE_SECONDS);
      tone.connect(volume).connect(audio.destination);
      tone.start(start + at);
      tone.stop(start + at + TONE_SECONDS);
    }
  } catch {
    // Ignored, as above.
  }
}
