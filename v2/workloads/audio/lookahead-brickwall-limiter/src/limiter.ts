import { dequePushWindow, dequeReset } from "./deque";

// 5 ms lookahead at 48 kHz = 240 samples; 256-entry power-of-2 ring FIFO
export const SAMPLE_RATE: f32 = 48000.0;
export const LOOKAHEAD_SAMPLES: i32 = 240;
export const FIFO_CAP: i32 = 256;
export const FIFO_MASK: i32 = FIFO_CAP - 1;

const FIFO_L: usize = memory.data(FIFO_CAP * 4);
const FIFO_R: usize = memory.data(FIFO_CAP * 4);

// 4-tap polyphase Lanczos-2 true-peak filter phases (phase 0.25, 0.50, 0.75)
const PHASE1_TAPS: usize = memory.data<f32>([-0.0884, 0.8920, 0.2464, -0.0500]);
const PHASE2_TAPS: usize = memory.data<f32>([-0.1250, 0.6250, 0.6250, -0.1250]);
const PHASE3_TAPS: usize = memory.data<f32>([-0.0500, 0.2464, 0.8920, -0.0884]);

// 4-sample history shift registers for L and R true-peak oversampling
const HIST_L: usize = memory.data(16);
const HIST_R: usize = memory.data(16);

let fifoWritePos: i32 = 0;
let gainEnv: f32 = 1.0;

export function limiterReset(): void {
  dequeReset();
  fifoWritePos = 0;
  gainEnv = 1.0;
  const zero = f32x4.splat(0.0);
  v128.store(HIST_L, zero);
  v128.store(HIST_R, zero);
  for (let i: i32 = 0; i < FIFO_CAP; i += 4) {
    v128.store(FIFO_L + (<usize>i << 2), zero);
    v128.store(FIFO_R + (<usize>i << 2), zero);
  }
}

@inline
function hsumF32x4(v: v128): f32 {
  const hi = f32x4.extract_lane(v, 2) + f32x4.extract_lane(v, 3);
  const lo = f32x4.extract_lane(v, 0) + f32x4.extract_lane(v, 1);
  return lo + hi;
}

@inline
function computeTruePeak4x(l: f32, r: f32): f32 {
  // Shift 4-sample history window
  const l0 = load<f32>(HIST_L + 4);
  const l1 = load<f32>(HIST_L + 8);
  const l2 = load<f32>(HIST_L + 12);
  store<f32>(HIST_L + 0, l0);
  store<f32>(HIST_L + 4, l1);
  store<f32>(HIST_L + 8, l2);
  store<f32>(HIST_L + 12, l);

  const r0 = load<f32>(HIST_R + 4);
  const r1 = load<f32>(HIST_R + 8);
  const r2 = load<f32>(HIST_R + 12);
  store<f32>(HIST_R + 0, r0);
  store<f32>(HIST_R + 4, r1);
  store<f32>(HIST_R + 8, r2);
  store<f32>(HIST_R + 12, r);

  const vl = v128.load(HIST_L);
  const vr = v128.load(HIST_R);
  const p1 = v128.load(PHASE1_TAPS);
  const p2 = v128.load(PHASE2_TAPS);
  const p3 = v128.load(PHASE3_TAPS);

  let peak: f32 = Mathf.max(Mathf.abs(l1), Mathf.abs(r1));
  peak = Mathf.max(peak, Mathf.abs(hsumF32x4(f32x4.mul(vl, p1))));
  peak = Mathf.max(peak, Mathf.abs(hsumF32x4(f32x4.mul(vl, p2))));
  peak = Mathf.max(peak, Mathf.abs(hsumF32x4(f32x4.mul(vl, p3))));
  peak = Mathf.max(peak, Mathf.abs(hsumF32x4(f32x4.mul(vr, p1))));
  peak = Mathf.max(peak, Mathf.abs(hsumF32x4(f32x4.mul(vr, p2))));
  peak = Mathf.max(peak, Mathf.abs(hsumF32x4(f32x4.mul(vr, p3))));
  return peak;
}

export function limiterProcessBlock(
  inL: usize,
  inR: usize,
  outL: usize,
  outR: usize,
  numSamples: i32,
  ceiling: f32,
  driveGain: f32
): f32 {
  const atkCoef: f32 = 0.045;  // Fast lookahead ramp-down over ~5ms
  const relCoef: f32 = 0.9992; // Smooth release
  let maxOutAbs: f32 = 0.0;

  for (let n: i32 = 0; n < numSamples; n++) {
    const off = <usize>n << 2;
    const xl = load<f32>(inL + off) * driveGain;
    const xr = load<f32>(inR + off) * driveGain;

    // Push into 5ms lookahead FIFO
    const wSlot = <usize>(fifoWritePos & FIFO_MASK) << 2;
    store<f32>(FIFO_L + wSlot, xl);
    store<f32>(FIFO_R + wSlot, xr);

    // Track 4x true peak across lookahead window with O(1) monotonic deque
    const tp = computeTruePeak4x(xl, xr);
    const windowMax = dequePushWindow(fifoWritePos, tp, LOOKAHEAD_SAMPLES);

    const targetGain: f32 = windowMax > ceiling ? ceiling / windowMax : 1.0;
    if (targetGain < gainEnv) {
      gainEnv = gainEnv + atkCoef * (targetGain - gainEnv);
    } else {
      gainEnv = relCoef * gainEnv + (1.0 - relCoef) * targetGain;
    }

    // Read sample delayed by LOOKAHEAD_SAMPLES (aligned with deque window!)
    const rSlot = <usize>((fifoWritePos - LOOKAHEAD_SAMPLES + 1) & FIFO_MASK) << 2;
    const dl = load<f32>(FIFO_L + rSlot);
    const dr = load<f32>(FIFO_R + rSlot);

    // Brickwall safety clamp guarantees zero overshoot even on instantaneous spikes
    const samplePeak = Mathf.max(Mathf.abs(dl), Mathf.abs(dr));
    let appliedGain = gainEnv;
    if (samplePeak * appliedGain > ceiling) {
      appliedGain = ceiling / samplePeak;
    }

    const yl = dl * appliedGain;
    const yr = dr * appliedGain;
    store<f32>(outL + off, yl);
    store<f32>(outR + off, yr);

    const outAbs = Mathf.max(Mathf.abs(yl), Mathf.abs(yr));
    if (outAbs > maxOutAbs) maxOutAbs = outAbs;

    fifoWritePos++;
  }

  return maxOutAbs;
}
