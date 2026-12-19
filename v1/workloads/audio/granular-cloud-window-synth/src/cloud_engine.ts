// Asynchronous granular cloud scheduler driving the 64-slot grain pool.

import { nextUniform, nextBipolar } from "./prng";
import { spawnGrain, renderPoolFrame } from "./grain_pool";
import { SOURCE_LEN } from "./source_buf";

export const SAMPLE_RATE: f64 = 44100.0;

let scanPos: f64 = 0.0;
let samplesUntilNextGrain: f64 = 0.0;

export function resetScheduler(initialScanPos: f64): void {
  scanPos = initialScanPos;
  samplesUntilNextGrain = 0.0;
}

function softLimit(x: f64): f64 {
  const ax = Math.abs(x);
  return x / (1.0 + 0.35 * ax);
}

export function renderCloudBlock(
  densityHz: f64,
  grainDurMs: f64,
  durJitter: f64,
  pitchRatio: f64,
  pitchScatter: f64,
  scanRate: f64,
  posJitterSamples: f64,
  panSpread: f64,
  grainAmp: f64,
  winType: i32,
  useCubic: bool,
  outL: usize,
  outR: usize,
  blockLen: i32
): void {
  const srcF = <f64>SOURCE_LEN;
  const meanIoSamples = SAMPLE_RATE / densityHz;

  for (let i: i32 = 0; i < blockLen; i++) {
    while (samplesUntilNextGrain <= 0.0) {
      const durMs = grainDurMs * (1.0 + durJitter * nextBipolar());
      const durSamples = durMs * 0.001 * SAMPLE_RATE;
      const pitch = pitchRatio * (1.0 + pitchScatter * nextBipolar());
      const pos = scanPos + posJitterSamples * nextBipolar();
      const pan = panSpread * nextBipolar();

      spawnGrain(
        pos,
        pitch > 0.1 ? pitch : 0.1,
        durSamples,
        pan,
        grainAmp,
        winType,
        useCubic
      );

      // Asynchronous Poisson-like inter-onset jitter [0.35x .. 1.65x]
      const ioJitter = 0.35 + 1.3 * nextUniform();
      samplesUntilNextGrain += meanIoSamples * ioJitter;
    }

    renderPoolFrame(outL, outR, i);

    const off = <usize>(i << 3);
    store<f64>(outL + off, softLimit(load<f64>(outL + off)));
    store<f64>(outR + off, softLimit(load<f64>(outR + off)));

    samplesUntilNextGrain -= 1.0;
    scanPos += scanRate;
    if (scanPos >= srcF) scanPos -= srcF;
    if (scanPos < 0.0) scanPos += srcF;
  }
}
