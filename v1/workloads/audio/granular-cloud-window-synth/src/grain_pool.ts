// 64-slot polyphonic grain pool using flat Structure-of-Arrays (SoA) linear memory
// for deterministic, zero-GC real-time rendering.

import { evalWindow } from "./windows";
import { readLinear, readHermite4, SOURCE_LEN } from "./source_buf";

export const MAX_GRAINS: i32 = 64;
const HALF_PI: f64 = 1.5707963267948966;

const G_ACTIVE: usize = memory.data(MAX_GRAINS);
const G_WINTYPE: usize = memory.data(MAX_GRAINS);
const G_CUBIC: usize = memory.data(MAX_GRAINS);
const G_AGE: usize = memory.data(MAX_GRAINS * 4);
const G_READ_POS: usize = memory.data(MAX_GRAINS * 8);
const G_READ_INC: usize = memory.data(MAX_GRAINS * 8);
const G_ENV_PHASE: usize = memory.data(MAX_GRAINS * 8);
const G_ENV_INC: usize = memory.data(MAX_GRAINS * 8);
const G_GAIN_L: usize = memory.data(MAX_GRAINS * 8);
const G_GAIN_R: usize = memory.data(MAX_GRAINS * 8);

let activeCount: i32 = 0;
let peakActiveCount: i32 = 0;
let totalSpawned: u64 = 0;
let stolenCount: u64 = 0;

export function resetGrainPool(): void {
  for (let i: i32 = 0; i < MAX_GRAINS; i++) {
    store<u8>(G_ACTIVE + <usize>i, 0);
    store<i32>(G_AGE + <usize>(i << 2), 0);
  }
  activeCount = 0;
  peakActiveCount = 0;
  totalSpawned = 0;
  stolenCount = 0;
}

export function getActiveCount(): i32 {
  return activeCount;
}

export function getPeakActiveCount(): i32 {
  return peakActiveCount;
}

export function getTotalSpawned(): u64 {
  return totalSpawned;
}

export function getStolenCount(): u64 {
  return stolenCount;
}

export function spawnGrain(
  startPos: f64,
  pitchRatio: f64,
  durSamples: f64,
  pan: f64, // [-1.0, +1.0]
  amp: f64,
  winType: i32,
  useCubic: bool
): void {
  let slot: i32 = -1;
  let oldestSlot: i32 = 0;
  let maxAge: i32 = -1;

  for (let i: i32 = 0; i < MAX_GRAINS; i++) {
    if (load<u8>(G_ACTIVE + <usize>i) == 0) {
      slot = i;
      break;
    }
    const age = load<i32>(G_AGE + <usize>(i << 2));
    if (age > maxAge) {
      maxAge = age;
      oldestSlot = i;
    }
  }

  if (slot < 0) {
    slot = oldestSlot;
    stolenCount += 1;
  } else {
    activeCount += 1;
    if (activeCount > peakActiveCount) {
      peakActiveCount = activeCount;
    }
  }

  // Wrap start position inside [0, SOURCE_LEN)
  const srcF = <f64>SOURCE_LEN;
  let pos = startPos % srcF;
  if (pos < 0.0) pos += srcF;

  // Equal-power stereo pan law
  const clampedPan = pan < -1.0 ? -1.0 : (pan > 1.0 ? 1.0 : pan);
  const angle = (clampedPan + 1.0) * 0.5 * HALF_PI;
  const gL = amp * Math.cos(angle);
  const gR = amp * Math.sin(angle);

  const fOff = <usize>(slot << 3);
  store<u8>(G_ACTIVE + <usize>slot, 1);
  store<u8>(G_WINTYPE + <usize>slot, <u8>winType);
  store<u8>(G_CUBIC + <usize>slot, useCubic ? 1 : 0);
  store<i32>(G_AGE + <usize>(slot << 2), 0);
  store<f64>(G_READ_POS + fOff, pos);
  store<f64>(G_READ_INC + fOff, pitchRatio);
  store<f64>(G_ENV_PHASE + fOff, 0.0);
  store<f64>(G_ENV_INC + fOff, 1.0 / (durSamples > 16.0 ? durSamples : 16.0));
  store<f64>(G_GAIN_L + fOff, gL);
  store<f64>(G_GAIN_R + fOff, gR);
  totalSpawned += 1;
}

export function renderPoolFrame(outL: usize, outR: usize, frameIdx: i32): void {
  let sumL: f64 = 0.0;
  let sumR: f64 = 0.0;
  const srcF = <f64>SOURCE_LEN;

  for (let i: i32 = 0; i < MAX_GRAINS; i++) {
    if (load<u8>(G_ACTIVE + <usize>i) == 0) continue;

    const fOff = <usize>(i << 3);
    const envPhase = load<f64>(G_ENV_PHASE + fOff);
    const envInc = load<f64>(G_ENV_INC + fOff);
    const nextPhase = envPhase + envInc;

    if (nextPhase >= 1.0) {
      store<u8>(G_ACTIVE + <usize>i, 0);
      activeCount -= 1;
      continue;
    }

    const winType = <i32>load<u8>(G_WINTYPE + <usize>i);
    const env = evalWindow(winType, nextPhase);

    const readPos = load<f64>(G_READ_POS + fOff);
    const readInc = load<f64>(G_READ_INC + fOff);
    const sample =
      load<u8>(G_CUBIC + <usize>i) != 0 ? readHermite4(readPos) : readLinear(readPos);

    const windowed = sample * env;
    sumL += windowed * load<f64>(G_GAIN_L + fOff);
    sumR += windowed * load<f64>(G_GAIN_R + fOff);

    let nextPos = readPos + readInc;
    if (nextPos >= srcF) nextPos -= srcF;
    store<f64>(G_READ_POS + fOff, nextPos);
    store<f64>(G_ENV_PHASE + fOff, nextPhase);
    store<i32>(G_AGE + <usize>(i << 2), load<i32>(G_AGE + <usize>(i << 2)) + 1);
  }

  const outOff = <usize>(frameIdx << 3);
  store<f64>(outL + outOff, sumL);
  store<f64>(outR + outOff, sumR);
}
