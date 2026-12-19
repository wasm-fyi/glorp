import {
  CLIP_THRESH,
  CLIPPED_PTR,
  DETECT_THRESH,
  MAX_RUNS,
  RESTORED_PTR,
  RUN_END_PTR,
  RUN_M0_PTR,
  RUN_M1_PTR,
  RUN_SIGN_PTR,
  RUN_START_PTR,
  TRACK_LEN,
} from "./arena";
import { simdEvalCubicHermite } from "./simd_declip";

@external("clip_hint", "clip_scan_4x_hinted")
declare function clipScan4xHinted(ptr: usize, start: i32, n: i32, thresh: f32): i32;

@inline
function loadSample(ptr: usize, idx: i32): f32 {
  return load<f32>(ptr + <usize>(idx << 2));
}

@inline
function storeSample(ptr: usize, idx: i32, v: f32): void {
  store<f32>(ptr + <usize>(idx << 2), v);
}

/**
 * Estimates C1 boundary slopes on the unclipped left/right shoulders using
 * weighted 3-point finite differences, then enforces constrained crest-matching
 * monotonicity so reconstructed peaks rise cleanly above CLIP_THRESH without
 * ringing or sign inversion.
 */
function fitConstrainedSlopes(
  ptr: usize,
  s: i32,
  e: i32,
  sign: f32,
  y0: f32,
  y1: f32
): u64 {
  const dx = <f32>(e - s + 1);

  // Left-shoulder 3-point backward quadratic derivative at x = s-1:
  // f'(0) = (3*f(0) - 4*f(-1) + f(-2)) / 2, damped by 0.85 for stability
  let m0: f32 = 0.0;
  if (s >= 3) {
    const f0 = loadSample(ptr, s - 1);
    const fm1 = loadSample(ptr, s - 2);
    const fm2 = loadSample(ptr, s - 3);
    m0 = (<f32>1.5 * f0 - <f32>2.0 * fm1 + <f32>0.5 * fm2) * <f32>0.9;
  } else {
    m0 = loadSample(ptr, s - 1) - loadSample(ptr, s - 2);
  }

  // Right-shoulder 3-point forward quadratic derivative at x = e:
  // f'(0) = (-3*f(0) + 4*f(1) - f(2)) / 2
  let m1: f32 = 0.0;
  if (e + 2 < TRACK_LEN) {
    const g0 = loadSample(ptr, e);
    const gp1 = loadSample(ptr, e + 1);
    const gp2 = loadSample(ptr, e + 2);
    m1 = (<f32>-1.5 * g0 + <f32>2.0 * gp1 - <f32>0.5 * gp2) * <f32>0.9;
  } else {
    m1 = loadSample(ptr, e + 1) - loadSample(ptr, e);
  }

  // Enforce same-sign outward crest slopes:
  // For positive clipped peak (sign > 0), left slope must enter upward (m0 > 0)
  // and right slope must exit downward (m1 < 0).
  const minSlope: f32 = <f32>0.012;
  const maxSlope: f32 = <f32>0.55;
  if (sign > 0.0) {
    if (m0 < minSlope) m0 = minSlope;
    if (m0 > maxSlope) m0 = maxSlope;
    if (m1 > -minSlope) m1 = -minSlope;
    if (m1 < -maxSlope) m1 = -maxSlope;
  } else {
    if (m0 > -minSlope) m0 = -minSlope;
    if (m0 < -maxSlope) m0 = -maxSlope;
    if (m1 < minSlope) m1 = minSlope;
    if (m1 > maxSlope) m1 = maxSlope;
  }

  // Limit peak overshoot under unconstrained Hermite (Kruger/Fritsch-Carlson cap)
  // Max excursion above midpoint is roughly (m0 - m1) * dx / 8.
  let m0dx = m0 * dx;
  let m1dx = m1 * dx;
  const maxHeadroom = <f32>0.75; // cap restored crest below ~1.47
  const estExcursion = Mathf.abs(m0dx - m1dx) * <f32>0.125;
  if (estExcursion > maxHeadroom) {
    const scale = maxHeadroom / estExcursion;
    m0dx *= scale;
    m1dx *= scale;
  }

  // Ensure reconstructed peak exceeds CLIP_THRESH if shoulder slope was shallow
  const avgEnd = <f32>0.5 * (y0 + y1);
  const neededExcursion = (CLIP_THRESH + <f32>0.015) - Mathf.abs(avgEnd);
  if (neededExcursion > 0.0 && estExcursion < neededExcursion) {
    const boost = neededExcursion / (estExcursion + <f32>1e-5);
    const clampedBoost = boost > <f32>2.5 ? <f32>2.5 : boost;
    m0dx *= clampedBoost;
    m1dx *= clampedBoost;
  }

  // Pack two f32 values into u64 bit payload
  const lo = <u64>reinterpret<u32>(m0dx);
  const hi = <u64>reinterpret<u32>(m1dx);
  return lo | (hi << 32);
}

export class DeclipStats {
  runCount: i32 = 0;
  repairedSamples: i32 = 0;
  maxRestoredPeak: f32 = 0.0;
}

export function detectAndRestoreClippedRuns(stats: DeclipStats): void {
  // Start restored buffer as an exact copy of the clipped track
  memory.copy(RESTORED_PTR, CLIPPED_PTR, <usize>(TRACK_LEN << 2));

  let runCount: i32 = 0;
  let pos: i32 = 4;

  // Phase 1: Branch-hinted SIMD scan to collect all clipped runs [s, e)
  while (pos < TRACK_LEN - 4 && runCount < MAX_RUNS) {
    const s = clipScan4xHinted(CLIPPED_PTR, pos, TRACK_LEN - 4, DETECT_THRESH);
    if (s >= TRACK_LEN - 4) break;

    const firstVal = loadSample(CLIPPED_PTR, s);
    const sign: f32 = firstVal >= 0.0 ? 1.0 : -1.0;

    let e = s + 1;
    while (e < TRACK_LEN - 4) {
      const v = loadSample(CLIPPED_PTR, e);
      if (v * sign < DETECT_THRESH) break;
      e++;
    }

    // Merge tiny 1-sample dips within the same clipped plateau
    while (e + 2 < TRACK_LEN - 4) {
      const next1 = loadSample(CLIPPED_PTR, e + 1);
      if (next1 * sign >= DETECT_THRESH) {
        e += 2;
        while (e < TRACK_LEN - 4 && loadSample(CLIPPED_PTR, e) * sign >= DETECT_THRESH) {
          e++;
        }
      } else {
        break;
      }
    }

    if (e - s >= 2 && s >= 3 && e + 3 < TRACK_LEN) {
      const y0 = loadSample(CLIPPED_PTR, s - 1);
      const y1 = loadSample(CLIPPED_PTR, e);
      const packed = fitConstrainedSlopes(CLIPPED_PTR, s, e, sign, y0, y1);
      const m0dx = reinterpret<f32>(<u32>(packed & 0xFFFFFFFF));
      const m1dx = reinterpret<f32>(<u32>(packed >> 32));

      store<i32>(RUN_START_PTR + <usize>(runCount << 2), s);
      store<i32>(RUN_END_PTR + <usize>(runCount << 2), e);
      store<f32>(RUN_SIGN_PTR + <usize>(runCount << 2), sign);
      store<f32>(RUN_M0_PTR + <usize>(runCount << 2), m0dx);
      store<f32>(RUN_M1_PTR + <usize>(runCount << 2), m1dx);
      runCount++;
    }

    pos = e + 1;
  }

  // Phase 2: Reconstruct all detected runs using relaxed-SIMD cubic Hermite evaluator
  let repaired: i32 = 0;
  let maxPeak: f32 = 0.0;
  for (let r: i32 = 0; r < runCount; r++) {
    const s = load<i32>(RUN_START_PTR + <usize>(r << 2));
    const e = load<i32>(RUN_END_PTR + <usize>(r << 2));
    const m0dx = load<f32>(RUN_M0_PTR + <usize>(r << 2));
    const m1dx = load<f32>(RUN_M1_PTR + <usize>(r << 2));
    const y0 = loadSample(RESTORED_PTR, s - 1);
    const y1 = loadSample(RESTORED_PTR, e);

    const runPeak = simdEvalCubicHermite(RESTORED_PTR, s, e, y0, y1, m0dx, m1dx);
    if (runPeak > maxPeak) maxPeak = runPeak;
    repaired += (e - s);

    // Light 3-tap C1 shoulder smoothing at entry/exit boundaries
    const leftBlend = <f32>0.25 * loadSample(RESTORED_PTR, s - 2) +
                      <f32>0.50 * loadSample(RESTORED_PTR, s - 1) +
                      <f32>0.25 * loadSample(RESTORED_PTR, s);
    const rightBlend = <f32>0.25 * loadSample(RESTORED_PTR, e - 1) +
                       <f32>0.50 * loadSample(RESTORED_PTR, e) +
                       <f32>0.25 * loadSample(RESTORED_PTR, e + 1);
    storeSample(RESTORED_PTR, s - 1, leftBlend);
    storeSample(RESTORED_PTR, e, rightBlend);
  }

  stats.runCount = runCount;
  stats.repairedSamples = repaired;
  stats.maxRestoredPeak = maxPeak;
}
