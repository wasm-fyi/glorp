import { TABLE_SIZE, fft1024 } from "./fft";
import { buildMipmapBank, getWorkRePtr, getWorkImPtr } from "./wavetable";
import { evalWavetableOsc } from "./oscillator";

@inline
function fnv1a64Step(h: u64, val: u32): u64 {
  h ^= <u64>val;
  return h * 1099511628211;
}

function verifyAntiAliasing(): bool {
  // Render 1024 samples at f = 6000 Hz @ 48000 Hz (period = 8 samples, bin 128).
  // Max non-aliased harmonic is bin 512 (4th harmonic). Verify higher harmonics near Nyquist are minimal.
  const rePtr: usize = getWorkRePtr();
  const imPtr: usize = getWorkImPtr();
  const phaseInc: f32 = 6000.0 / 48000.0;
  let phase: f32 = 0.0;

  for (let i: i32 = 0; i < TABLE_SIZE; i++) {
    const sample: f32 = evalWavetableOsc(phase, phaseInc, 0.25);
    const off: usize = <usize>i << 2;
    store<f32>(rePtr + off, sample);
    store<f32>(imPtr + off, 0.0);
    phase += phaseInc;
    if (phase >= 1.0) phase -= 1.0;
  }

  fft1024(rePtr, imPtr, false);

  // Measure energy in non-harmonic bins above bin 400
  let totalEnergy: f32 = 0.0;
  let aliasEnergy: f32 = 0.0;
  for (let k: i32 = 1; k < TABLE_SIZE >> 1; k++) {
    const off: usize = <usize>k << 2;
    const re: f32 = load<f32>(rePtr + off);
    const im: f32 = load<f32>(imPtr + off);
    const e: f32 = re * re + im * im;
    totalEnergy += e;
    if ((k % 128) != 0 && k > 64) {
      aliasEnergy += e;
    }
  }
  return totalEnergy > 100.0 && (aliasEnergy / totalEnergy) < 1e-4;
}

export function benchmark(): u64 {
  buildMipmapBank();
  if (!verifyAntiAliasing()) {
    return 0xDEAD0001;
  }

  const sampleRate: f32 = 48000.0;
  const numSamples: i32 = 2048;
  const numVoices: i32 = 6;
  let checksum: u64 = 14695981039346656037;

  // Sweep 6 polyphonic voices across 10 octaves (27.5 Hz .. 18 kHz) with continuous wavetable morphing
  for (let v: i32 = 0; v < numVoices; v++) {
    let phase: f32 = <f32>v * 0.137;
    const baseFreq: f32 = 27.5 * Mathf.pow(2.0, <f32>v * 0.75);
    const endFreq: f32 = 18000.0 / (1.0 + <f32>v * 0.25);
    const ratio: f32 = endFreq / baseFreq;

    for (let s: i32 = 0; s < numSamples; s++) {
      const t: f32 = <f32>s / <f32>(numSamples - 1);
      const freq: f32 = baseFreq * Mathf.pow(ratio, t);
      const phaseInc: f32 = freq / sampleRate;
      const morph: f32 = 7.0 * (0.5 + 0.5 * Mathf.sin(<f32>(2.0 * Math.PI) * (t * 1.5 + <f32>v * 0.17)));

      const out: f32 = evalWavetableOsc(phase, phaseInc, morph);
      phase += phaseInc;
      if (phase >= 1.0) phase -= 1.0;

      checksum = fnv1a64Step(checksum, reinterpret<u32>(out));
    }
  }

  return checksum;
}
