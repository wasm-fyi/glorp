import { computeChristoffel } from "./christoffel";
import {
  integrateExpMap,
  lastArcLength,
  lastSpeedDrift,
  MAX_STATE,
  parallelTransport,
} from "./integrator";
import { FNV_OFFSET, fnvMixF64, fnvMixU64, getF64, setF64 } from "./mem";
import { evalMetric, initMetricGrid, invertMetric } from "./metric";
import { lastShootIters, lastShootResidual, solveGeodesicBVP } from "./shooting";

const pBuf: usize = memory.data(3 * 8);
const qBuf: usize = memory.data(3 * 8);
const v0Buf: usize = memory.data(3 * 8);
const u0Buf: usize = memory.data(3 * 8);
const u1Buf: usize = memory.data(3 * 8);
const outState: usize = memory.data(MAX_STATE * 8);
const chkG: usize = memory.data(9 * 8);
const chkGInv: usize = memory.data(9 * 8);
const chkGamma: usize = memory.data(27 * 8);

function verifyManifoldInvariants(): bool {
  // 1. Flat Euclidean 2D geodesic must be an exact straight line
  setF64(pBuf, 0, -0.7);
  setF64(pBuf, 1, 0.3);
  setF64(qBuf, 0, 1.1);
  setF64(qBuf, 1, -0.5);
  if (!solveGeodesicBVP(0, 2, pBuf, qBuf, v0Buf, 16)) return false;
  if (Math.abs(getF64(v0Buf, 0) - 1.8) > 1e-10) return false;
  if (Math.abs(getF64(v0Buf, 1) + 0.8) > 1e-10) return false;

  // 2. 2D Metric grid SPD & Christoffel lower-index symmetry
  setF64(pBuf, 0, 0.45);
  setF64(pBuf, 1, -0.65);
  evalMetric(1, 2, pBuf, chkG);
  if (!invertMetric(2, chkG, chkGInv)) return false;
  computeChristoffel(1, 2, pBuf, chkGamma);
  for (let k: i32 = 0; k < 2; k++) {
    if (Math.abs(getF64(chkGamma, (k * 2 + 0) * 2 + 1) - getF64(chkGamma, (k * 2 + 1) * 2 + 0)) > 1e-12) {
      return false;
    }
  }

  // 3. 3D Curved manifold SPD & Christoffel symmetry
  setF64(pBuf, 0, 0.3);
  setF64(pBuf, 1, -0.4);
  setF64(pBuf, 2, 0.5);
  evalMetric(2, 3, pBuf, chkG);
  if (!invertMetric(3, chkG, chkGInv)) return false;
  computeChristoffel(2, 3, pBuf, chkGamma);
  for (let k: i32 = 0; k < 3; k++) {
    for (let i: i32 = 0; i < 3; i++) {
      for (let j: i32 = i + 1; j < 3; j++) {
        const gij: f64 = getF64(chkGamma, (k * 3 + i) * 3 + j);
        const gji: f64 = getF64(chkGamma, (k * 3 + j) * 3 + i);
        if (Math.abs(gij - gji) > 1e-12) return false;
      }
    }
  }
  return true;
}

export function benchmark(): u64 {
  initMetricGrid();
  if (!verifyManifoldInvariants()) return 0xDEAD0001;

  let hash: u64 = FNV_OFFSET;

  // Phase 1: 8 geodesic shooting problems on the 2D warped metric-tensor grid
  for (let k: i32 = 0; k < 8; k++) {
    const a: f64 = <f64>k * (2.0 * Math.PI / 8.0);
    setF64(pBuf, 0, -1.1 * Math.cos(a) + 0.15 * Math.sin(2.0 * a));
    setF64(pBuf, 1, -1.1 * Math.sin(a));
    setF64(qBuf, 0, 1.15 * Math.cos(a + 0.35));
    setF64(qBuf, 1, 1.15 * Math.sin(a + 0.35));

    if (!solveGeodesicBVP(1, 2, pBuf, qBuf, v0Buf, 40)) {
      return 0xDEAD0100 | <u64>k;
    }
    if (lastShootResidual > 1e-7) {
      return 0xDEAD0200 | <u64>k;
    }

    integrateExpMap(1, 2, pBuf, v0Buf, 48, outState);
    if (lastSpeedDrift > 1e-5) {
      return 0xDEAD0300 | <u64>k;
    }

    setF64(u0Buf, 0, -getF64(v0Buf, 1) * 0.5);
    setF64(u0Buf, 1, getF64(v0Buf, 0) * 0.5);
    const ptDrift: f64 = parallelTransport(1, 2, pBuf, v0Buf, u0Buf, 48, u1Buf);
    if (ptDrift > 1e-5) {
      return 0xDEAD0400 | <u64>k;
    }

    hash = fnvMixU64(hash, <u64>lastShootIters);
    hash = fnvMixF64(hash, lastArcLength);
    hash = fnvMixF64(hash, getF64(v0Buf, 0));
    hash = fnvMixF64(hash, getF64(v0Buf, 1));
    hash = fnvMixF64(hash, getF64(u1Buf, 0));
    hash = fnvMixF64(hash, getF64(u1Buf, 1));
  }

  // Phase 2: 6 geodesic shooting problems on the 3D curved Riemannian manifold
  for (let k: i32 = 0; k < 6; k++) {
    const t: f64 = <f64>k * (2.0 * Math.PI / 6.0);
    setF64(pBuf, 0, -0.8 * Math.cos(t));
    setF64(pBuf, 1, -0.8 * Math.sin(t));
    setF64(pBuf, 2, -0.45 + 0.15 * Math.cos(2.0 * t));

    setF64(qBuf, 0, 0.85 * Math.cos(t + 0.5));
    setF64(qBuf, 1, 0.85 * Math.sin(t + 0.5));
    setF64(qBuf, 2, 0.5 - 0.15 * Math.sin(2.0 * t));

    if (!solveGeodesicBVP(2, 3, pBuf, qBuf, v0Buf, 36)) {
      return 0xDEAD0500 | <u64>k;
    }
    integrateExpMap(2, 3, pBuf, v0Buf, 40, outState);
    if (lastSpeedDrift > 1e-5) {
      return 0xDEAD0600 | <u64>k;
    }

    setF64(u0Buf, 0, 0.3);
    setF64(u0Buf, 1, -0.2);
    setF64(u0Buf, 2, 0.4);
    const ptDrift3: f64 = parallelTransport(2, 3, pBuf, v0Buf, u0Buf, 40, u1Buf);
    if (ptDrift3 > 1e-5) {
      return 0xDEAD0700 | <u64>k;
    }

    hash = fnvMixU64(hash, <u64>lastShootIters);
    hash = fnvMixF64(hash, lastArcLength);
    for (let d: i32 = 0; d < 3; d++) {
      hash = fnvMixF64(hash, getF64(v0Buf, d));
      hash = fnvMixF64(hash, getF64(u1Buf, d));
    }
  }

  return hash;
}
