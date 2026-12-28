// The quiet music under the voice, made here so that the film needs no licence: slow chords and a few soft plucks, in C,
// the key of most of Luna's own sounds (scripts/notch/make-sounds.py). Pure: the same length and voice give the same samples.

const NOTES = { C: 0, D: 2, E: 4, F: 5, G: 7, A: 9, B: 11 };
const hertz = n => 440 * 2 ** ((NOTES[n[0]] + 12 * (Number(n[1]) + 1) - 69) / 12);

const CHORDS = [['C2', 'G3', 'E4', 'B4', 'D5'], ['A2', 'E3', 'C4', 'G4', 'B4'], ['F2', 'C4', 'E4', 'A4', 'G5'], ['G2', 'D4', 'A4', 'C5', 'E5']];
const PLUCKS = ['C5', 'E5', 'G5', 'A5', 'D6', 'E6', 'G4', 'A4'];
const BAR = 8, SWELL = 2.6, STEP = 1, UNDER = 0.42;

/** How much the voice speaks, 0 to 1, a hundred times a second: it stays up over the short silences between sentences. */
export function presence(voice, rate) {
  const step = Math.round(rate / 100), out = new Float32Array(Math.ceil(voice.length / step));
  let held = 0, now = 0;
  for (let i = 0; i < out.length; i++) {
    let peak = 0;
    for (let k = i * step; k < Math.min(voice.length, (i + 1) * step); k++) peak = Math.max(peak, Math.abs(voice[k]));
    held = peak > 0.02 ? 80 : held - 1;
    now += ((held > 0 ? 1 : 0) - now) * (held > 0 ? 0.05 : 0.014);
    out[i] = now;
  }
  return out;
}

/** The left and the right channel, `dur` seconds of each. `voice` is what `presence` gives. */
export function bed(dur, rate, voice) {
  const n = Math.round(dur * rate), left = new Float32Array(n), right = new Float32Array(n), turn = 2 * Math.PI / rate;
  const tone = (at, length, hz, level, pan, shape, partials) => {
    const from = Math.round(at * rate), to = Math.min(n, Math.round((at + length) * rate));
    for (let i = Math.max(0, from); i < to; i++) {
      const t = (i - from) / rate, a = level * shape(t, length);
      let l = 0, r = 0;
      // A hair of detune between the ears makes one sine wide.
      for (const [times, much] of partials) { l += much * Math.sin(turn * hz * times * 1.0012 * i); r += much * Math.sin(turn * hz * times * 0.9988 * i) }
      left[i] += a * l * (1 - pan); right[i] += a * r * (1 + pan);
    }
  };
  const swell = (t, length) => Math.sin(Math.PI / 2 * Math.min(1, t / SWELL)) ** 2 * Math.sin(Math.PI / 2 * Math.min(1, (length - t) / SWELL)) ** 2;
  const struck = t => Math.min(1, t / 0.012) * Math.exp(-t * 3.2);
  for (let bar = 0; bar * BAR < dur; bar++)
    CHORDS[bar % CHORDS.length].forEach((note, k) => tone(bar * BAR - SWELL / 2, BAR + SWELL, hertz(note), k ? 0.05 : 0.085, k ? (k % 2 ? -0.35 : 0.35) : 0, swell, [[1, 1], [2, 0.22], [3, 0.05]]));
  let seed = 11;
  const chance = () => (seed = (seed * 16807) % 2147483647) / 2147483647;
  for (let at = STEP * 2; at < dur - 5; at += STEP) {
    const plays = chance() < 0.42, hz = hertz(PLUCKS[Math.floor(chance() * PLUCKS.length)]), pan = chance() - 0.5;
    if (plays) for (let echo = 0; echo < 3; echo++) tone(at + echo * 0.75, 1.8, hz, 0.075 * 0.38 ** echo, echo % 2 ? -pan : pan, struck, [[1, 1], [2, 0.2], [4, 0.04]]);
  }
  for (let i = 0; i < n; i++) {
    const t = i / rate, speaks = voice[Math.min(voice.length - 1, Math.floor(t * 100))] ?? 0;
    const a = Math.min(1, t / 1.8, Math.max(0, dur - t) / 3.5) ** 2 * (1 - (1 - UNDER) * speaks);
    left[i] *= a; right[i] *= a;
  }
  return [left, right];
}
