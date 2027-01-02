/**
 * Writes the sound of the offer notification (ADR-0008): the chime of
 * src/recycler/offerAlert.ts, then silence up to 3 s, because Android repeats the
 * file without a pause. Run it only to change the sound, and then also change the
 * channel id in OfferNotifications.java:
 *   node app/scripts/offer-chime.mjs
 */
import { writeFileSync } from 'node:fs';

const RATE = 22_050;
const SECONDS = 3;
const NOTES = [
  { at: 0, hz: 783.99, seconds: 0.5 },
  { at: 0.13, hz: 987.77, seconds: 0.5 },
  { at: 0.26, hz: 1174.66, seconds: 0.5 },
  { at: 0.39, hz: 1567.98, seconds: 1.1 },
];
const PARTIALS = [
  { ratio: 1, level: 1 },
  { ratio: 2, level: 0.3 },
  { ratio: 3, level: 0.1 },
];
const ATTACK = 0.012;
const SILENCE = 0.0001;

const samples = new Float64Array(RATE * SECONDS);
for (const note of NOTES) {
  const first = Math.round(note.at * RATE);
  for (let i = 0; i < note.seconds * RATE; i++) {
    const t = i / RATE;
    for (const { ratio, level } of PARTIALS) {
      const volume =
        t < ATTACK
          ? SILENCE * (level / SILENCE) ** (t / ATTACK)
          : level * (SILENCE / level) ** ((t - ATTACK) / (note.seconds - ATTACK));
      samples[first + i] += volume * Math.sin(2 * Math.PI * note.hz * ratio * t);
    }
  }
}
const loudest = samples.reduce((max, sample) => Math.max(max, Math.abs(sample)), 0);

// 16-bit mono WAV.
const file = Buffer.alloc(44 + samples.length * 2);
file.write('RIFF', 0);
file.writeUInt32LE(file.length - 8, 4);
file.write('WAVEfmt ', 8);
file.writeUInt32LE(16, 16);
file.writeUInt16LE(1, 20);
file.writeUInt16LE(1, 22);
file.writeUInt32LE(RATE, 24);
file.writeUInt32LE(RATE * 2, 28);
file.writeUInt16LE(2, 32);
file.writeUInt16LE(16, 34);
file.write('data', 36);
file.writeUInt32LE(samples.length * 2, 40);
samples.forEach((sample, i) => {
  file.writeInt16LE(Math.round((sample / loudest) * 0.95 * 32_767), 44 + i * 2);
});
writeFileSync(
  new URL('../android/app/src/main/res/raw/offer_chime.wav', import.meta.url),
  file,
);
