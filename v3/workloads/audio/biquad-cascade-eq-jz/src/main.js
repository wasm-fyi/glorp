// 4-stage cascaded second-order IIR biquad parametric equalizer + RMS/peak metering.
const N_SAMPLES = 4096;
const N_STAGES = 4;

const signal = new Float64Array(N_SAMPLES);
const b0 = new Float64Array(N_STAGES);
const b1 = new Float64Array(N_STAGES);
const b2 = new Float64Array(N_STAGES);
const a1 = new Float64Array(N_STAGES);
const a2 = new Float64Array(N_STAGES);
const z1 = new Float64Array(N_STAGES);
const z2 = new Float64Array(N_STAGES);
const bandRms = new Float64Array(16);

function initBiquadPeaking(idx, fs, f0, q, dbGain) {
  const amp = Math.exp((dbGain * 0.05756462732485114)); // 10^(db/40)
  const w0 = (2.0 * 3.141592653589793 * f0) / fs;
  const cosw = Math.cos(w0);
  const sinw = Math.sin(w0);
  const alpha = sinw / (2.0 * q);
  const invA0 = 1.0 / (1.0 + alpha / amp);
  b0[idx] = (1.0 + alpha * amp) * invA0;
  b1[idx] = (-2.0 * cosw) * invA0;
  b2[idx] = (1.0 - alpha * amp) * invA0;
  a1[idx] = (-2.0 * cosw) * invA0;
  a2[idx] = (1.0 - alpha / amp) * invA0;
  z1[idx] = 0.0;
  z2[idx] = 0.0;
}

function generateAudio() {
  const fs = 48000.0;
  const tau = 2.0 * 3.141592653589793;
  let rng = 0x13579bdf >>> 0;
  for (let i = 0; i < N_SAMPLES; i++) {
    const t = i / fs;
    rng = (Math.imul(rng, 1664525) + 1013904223) >>> 0;
    const noise = ((rng >>> 8) / 16777216.0 - 0.5) * 0.08;
    const env = 0.5 + 0.5 * Math.sin(tau * 3.5 * t);
    signal[i] =
      env * (0.45 * Math.sin(tau * 110.0 * t) +
             0.30 * Math.sin(tau * 440.0 * t + 0.7) +
             0.20 * Math.sin(tau * 1760.0 * t + 1.3) +
             0.12 * Math.sin(tau * 5280.0 * t + 2.1)) + noise;
  }
}

function __workloadChecksum() {
  generateAudio();
  initBiquadPeaking(0, 48000.0, 120.0, 1.1, 4.5);
  initBiquadPeaking(1, 48000.0, 520.0, 1.6, -3.0);
  initBiquadPeaking(2, 48000.0, 2200.0, 1.4, 3.5);
  initBiquadPeaking(3, 48000.0, 6400.0, 0.9, -2.5);

  for (let i = 0; i < 16; i++) bandRms[i] = 0.0;

  let peak = 0.0;
  let totalEnergy = 0.0;
  const blockSize = N_SAMPLES >> 4;

  for (let n = 0; n < N_SAMPLES; n++) {
    let x = signal[n];
    for (let s = 0; s < N_STAGES; s++) {
      // Direct Form II Transposed
      const y = b0[s] * x + z1[s];
      z1[s] = b1[s] * x - a1[s] * y + z2[s];
      z2[s] = b2[s] * x - a2[s] * y;
      x = y;
    }
    signal[n] = x;
    const ax = Math.abs(x);
    if (ax > peak) peak = ax;
    const e = x * x;
    totalEnergy += e;
    const blk = (n / blockSize) | 0;
    bandRms[blk] += e;
  }

  let hash = 2166136261 >>> 0;
  for (let b = 0; b < 16; b++) {
    const rms = Math.sqrt(bandRms[b] / blockSize);
    const q = Math.floor(rms * 100000.0) | 0;
    hash = Math.imul(hash ^ (q & 0xffff), 16777619) >>> 0;
    hash = Math.imul(hash ^ ((q >>> 16) & 0xffff), 16777619) >>> 0;
  }
  for (let i = 0; i < N_SAMPLES; i += 64) {
    const q = Math.floor((signal[i] + 4.0) * 10000.0) | 0;
    hash = Math.imul(hash ^ (q & 0xffff), 16777619) >>> 0;
  }
  const qPeak = Math.floor(peak * 100000.0) | 0;
  const qTot = Math.floor(Math.sqrt(totalEnergy / N_SAMPLES) * 100000.0) | 0;
  hash = Math.imul(hash ^ qPeak, 16777619) >>> 0;
  hash = Math.imul(hash ^ qTot, 16777619) >>> 0;
  return hash >>> 0;
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
