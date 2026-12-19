import "./abort";
import {
  MAX_N,
  addUpperEntry,
  buildGrid3DSPD,
  buildGridSPD,
  finalizeUpperCSC,
  matN,
  resetMatrixBuilder,
  symMatVec,
} from "./csc";
import { postOrder } from "./etree";
import { choleskySolve, lNNZ, lastTreeDepth, ldiag, li, lp, lx, upLookingCholesky } from "./cholesky";

const rhsB = new StaticArray<f64>(MAX_N);
const solX = new StaticArray<f64>(MAX_N);
const checkAx = new StaticArray<f64>(MAX_N);

@inline
function mix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 1099511628211;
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

function relativeResidual(n: i32): f64 {
  symMatVec(solX, checkAx);
  let err2: f64 = 0.0;
  let b2: f64 = 0.0;
  for (let i: i32 = 0; i < n; i++) {
    const r = unchecked(checkAx[i]) - unchecked(rhsB[i]);
    err2 += r * r;
    const bi = unchecked(rhsB[i]);
    b2 += bi * bi;
  }
  return Math.sqrt(err2 / (b2 > 0.0 ? b2 : 1.0));
}

function verifyGolden(): u64 {
  // 1. Hand-crafted 6x6 sparse SPD matrix with non-trivial fill-in (ring + chord)
  resetMatrixBuilder(6);
  addUpperEntry(0, 0, 4.0);
  addUpperEntry(0, 1, -1.0);
  addUpperEntry(0, 4, -0.5);
  addUpperEntry(1, 1, 4.0);
  addUpperEntry(1, 2, -1.0);
  addUpperEntry(2, 2, 4.0);
  addUpperEntry(2, 3, -1.0);
  addUpperEntry(2, 5, -0.75);
  addUpperEntry(3, 3, 4.0);
  addUpperEntry(3, 4, -1.0);
  addUpperEntry(4, 4, 4.5);
  addUpperEntry(4, 5, -1.0);
  addUpperEntry(5, 5, 5.0);
  finalizeUpperCSC();

  if (!upLookingCholesky()) unreachable();

  for (let i: i32 = 0; i < 6; i++) {
    unchecked((rhsB[i] = <f64>(i + 1) * 1.25 - 2.0));
  }
  choleskySolve(rhsB, solX);
  if (relativeResidual(6) > 1e-12) unreachable();

  let h: u64 = 14695981039346656037;
  h = mix64(h, <u64>lNNZ);
  h = mix64(h, <u64>lastTreeDepth);
  for (let i: i32 = 0; i < 6; i++) {
    h = mix64(h, <u64><i64>Math.round(unchecked(ldiag[i]) * 65536.0));
  }
  return h;
}

export function benchmark(): u64 {
  rngState = 0x243f6a8885a308d3;
  let h = verifyGolden();

  // Suite of sparse SPD systems of increasing structural fill-in
  for (let c: i32 = 0; c < 4; c++) {
    if (c == 0) buildGridSPD(12, 12, false, false);
    else if (c == 1) buildGridSPD(14, 14, true, false);
    else if (c == 2) buildGridSPD(18, 18, false, true);
    else buildGrid3DSPD(7, 7, 7);

    if (!upLookingCholesky()) unreachable();

    const n = matN;
    for (let rhsIdx: i32 = 0; rhsIdx < 3; rhsIdx++) {
      for (let i: i32 = 0; i < n; i++) {
        const r = <f64><i32>(nextRand() % 1000) * 0.01 - 5.0;
        unchecked((rhsB[i] = r));
      }
      choleskySolve(rhsB, solX);
      if (relativeResidual(n) > 1e-9) unreachable();

      for (let i: i32 = 0; i < n; i += 3) {
        h = mix64(h, <u64><i64>Math.round(unchecked(solX[i]) * 4096.0));
      }
    }

    h = mix64(h, <u64>lNNZ);
    h = mix64(h, <u64>lastTreeDepth);
    h = mix64(h, <u64>unchecked(postOrder[n / 2]));
    const totalOffDiag = unchecked(lp[n]);
    for (let q: i32 = 0; q < totalOffDiag; q += 19) {
      h = mix64(h, <u64>unchecked(li[q]));
      h = mix64(h, <u64><i64>Math.round(unchecked(lx[q]) * 2048.0));
    }
  }

  return h;
}
