import "./abort";
import {
  MAX_IN_PTS,
  inX,
  inY,
  outX,
  outY,
  outputTotalOnLength,
  polylineLength,
  subCount,
  subStart,
} from "./path";
import { dashBuf, gResult, walkDashPattern } from "./dash";

@inline
function mix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 0x100000001b3;
  h ^= h >>> 33;
  h *= 0xff51afd7ed558ccd;
  h ^= h >>> 33;
  return h;
}

let rngState: u64 = 0x243f6a8885a308d3;

@inline
function nextRand(): u64 {
  rngState += 0x9e3779b97f4a7c15;
  let z = rngState;
  z = (z ^ (z >>> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >>> 27)) * 0x94d049bb133111eb;
  return z ^ (z >>> 31);
}

@inline
function fabs(v: f64): f64 {
  return v < 0.0 ? -v : v;
}

function verifyGoldenDashes(): u64 {
  let h: u64 = 0xcbf29ce484222325;

  // 1. Open segment [0,0] -> [100,0] with dash [10, 5], offset=0 -> 7 dashes, total on-length = 70
  unchecked((inX[0] = 0.0));
  unchecked((inY[0] = 0.0));
  unchecked((inX[1] = 100.0));
  unchecked((inY[1] = 0.0));
  unchecked((dashBuf[0] = 10.0));
  unchecked((dashBuf[1] = 5.0));
  if (!walkDashPattern(2, false, 2, 0.0)) return 0;
  if (gResult.numSubpaths != 7) return 0;
  const on1 = outputTotalOnLength(gResult.numSubpaths);
  if (fabs(on1 - 70.0) > 1e-6) return 0;
  h = mix64(h, <u64>gResult.numSubpaths);

  // 2. Odd-length dash [6, 4, 2] -> period 24, square perimeter 400 -> 16.666 cycles
  unchecked((inX[0] = 0.0));
  unchecked((inY[0] = 0.0));
  unchecked((inX[1] = 100.0));
  unchecked((inY[1] = 0.0));
  unchecked((inX[2] = 100.0));
  unchecked((inY[2] = 100.0));
  unchecked((inX[3] = 0.0));
  unchecked((inY[3] = 100.0));
  unchecked((dashBuf[0] = 6.0));
  unchecked((dashBuf[1] = 4.0));
  unchecked((dashBuf[2] = 2.0));
  if (!walkDashPattern(4, true, 3, -4.0)) return 0;
  if (fabs(gResult.period - 24.0) > 1e-9) return 0;
  const on2 = outputTotalOnLength(gResult.numSubpaths);
  if (on2 <= 0.0 || on2 >= 400.0) return 0;
  h = mix64(h, <u64>Math.round(on2 * 1024.0));

  return h;
}

export function benchmark(): u64 {
  rngState = 0x243f6a8885a308d3;
  let checksum = verifyGoldenDashes();
  if (checksum == 0) return 0xDEAD0001;

  for (let round: i32 = 0; round < 24; round++) {
    const nPts: i32 = 16 + <i32>(nextRand() % 48);
    const closed: bool = (round & 1) == 0;

    // Generate deterministic star/spiral polygon
    for (let i: i32 = 0; i < nPts; i++) {
      const angle: f64 = (<f64>i / <f64>nPts) * 6.283185307179586 * (closed ? 1.0 : 2.5);
      const rad: f64 = closed
        ? 60.0 + ((i & 1) == 0 ? 55.0 : 0.0) + <f64>(nextRand() % 20)
        : 15.0 + <f64>i * 4.2;
      unchecked((inX[i] = 200.0 + rad * Math.cos(angle)));
      unchecked((inY[i] = 200.0 + rad * Math.sin(angle)));
    }

    const dashCount: i32 = 2 + <i32>(nextRand() % 5);
    for (let d: i32 = 0; d < dashCount; d++) {
      unchecked((dashBuf[d] = 3.0 + <f64>(nextRand() % 18) + <f64>(nextRand() % 16) * 0.125));
    }
    const phase: f64 = <f64>(<i32>(nextRand() % 60) - 30) * 0.5;

    if (!walkDashPattern(nPts, closed, dashCount, phase)) {
      return 0xDEAD0002;
    }

    const totalLen = polylineLength(nPts, closed);
    const onLen = outputTotalOnLength(gResult.numSubpaths);
    if (onLen > totalLen + 1e-4) {
      return 0xDEAD0003;
    }

    checksum = mix64(checksum, <u64>gResult.numSubpaths);
    checksum = mix64(checksum, <u64>gResult.numPoints);
    checksum = mix64(checksum, <u64>Math.round(onLen * 256.0));

    for (let s: i32 = 0; s < gResult.numSubpaths; s += 3) {
      const idx = unchecked(subStart[s]);
      const cnt = unchecked(subCount[s]);
      const qx = <u64><i64>Math.round(unchecked(outX[idx]) * 128.0);
      const qy = <u64><i64>Math.round(unchecked(outY[idx]) * 128.0);
      checksum = mix64(checksum, (qx << 32) ^ qy ^ <u64>cnt);
    }
  }

  return checksum;
}
