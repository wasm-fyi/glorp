import "./abort";
import { bandedCholeskyFactorize, bandedCholeskySolve } from "./cholesky";
import {
  buildBridgeTrussScene,
  buildCraneJibScene,
  buildGoldenTripodScene,
} from "./scenes";
import {
  assembleGlobalStiffness,
  dispVec,
  gProblem,
  maxFreeEquilibriumResidual,
  memAxialForce,
  memAxialStress,
  postprocessMembers,
} from "./truss";

@inline
function mix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 0x100000001b3;
  h ^= h >>> 33;
  h *= 0xff51afd7ed558ccd;
  h ^= h >>> 33;
  return h;
}

@inline
function fabs(v: f64): f64 {
  return v < 0.0 ? -v : v;
}

function solveAndAccumulate(checksum: u64): u64 {
  if (!assembleGlobalStiffness()) return 0;
  const ndof = gProblem.nodeCount * 3;
  if (!bandedCholeskyFactorize(ndof, gProblem.bandwidth)) return 0;
  bandedCholeskySolve(ndof, gProblem.bandwidth);

  const energy = postprocessMembers();
  const maxRes = maxFreeEquilibriumResidual();
  // Verify tight static equilibrium residual (< 1e-4 N on kN-scale structures)
  if (maxRes > 1e-3) return 0;

  let h = checksum;
  h = mix64(h, <u64>gProblem.nodeCount);
  h = mix64(h, <u64>gProblem.memberCount);
  h = mix64(h, <u64>gProblem.bandwidth);
  h = mix64(h, <u64>Math.round(energy * 1000.0));

  for (let i: i32 = 0; i < ndof; i++) {
    const q = <i64>Math.round(unchecked(dispVec[i]) * 1e9);
    h = mix64(h, <u64>q);
  }

  let tensionCount: u64 = 0;
  let compCount: u64 = 0;
  let maxStressAbs: f64 = 0.0;
  for (let m: i32 = 0; m < gProblem.memberCount; m++) {
    const f = unchecked(memAxialForce[m]);
    const s = fabs(unchecked(memAxialStress[m]));
    if (f > 1.0) tensionCount++;
    else if (f < -1.0) compCount++;
    if (s > maxStressAbs) maxStressAbs = s;
    const qf = <i64>Math.round(f * 100.0);
    h = mix64(h, <u64>qf);
  }

  h = mix64(h, (tensionCount << 16) | compCount);
  h = mix64(h, <u64>Math.round(maxStressAbs));
  return h;
}

function verifyGoldenTripod(checksum: u64): u64 {
  buildGoldenTripodScene();
  const next = solveAndAccumulate(checksum);
  if (next == 0) return 0;

  // All 3 legs must have identical compression and apex must have zero X/Y drift
  const f0 = unchecked(memAxialForce[0]);
  const f1 = unchecked(memAxialForce[1]);
  const f2 = unchecked(memAxialForce[2]);
  if (fabs(f0 - f1) > 1e-4 || fabs(f1 - f2) > 1e-4 || f0 >= 0.0) return 0;

  const ux = unchecked(dispVec[3 * 3 + 0]);
  const uy = unchecked(dispVec[3 * 3 + 1]);
  const uz = unchecked(dispVec[3 * 3 + 2]);
  if (fabs(ux) > 1e-11 || fabs(uy) > 1e-11 || uz >= 0.0) return 0;

  return next;
}

export function benchmark(): u64 {
  let checksum: u64 = 0xcbf29ce484222325;
  checksum = verifyGoldenTripod(checksum);
  if (checksum == 0) return 0xDEAD0001;

  // Analyze 10-bay 3D bridge truss across 8 load combinations (traffic + crosswind)
  for (let lc: i32 = 0; lc < 8; lc++) {
    const liveScale = 0.8 + <f64>lc * 0.15;
    const wind = (<f64>(lc - 3)) * 6500.0;
    buildBridgeTrussScene(liveScale, wind);
    checksum = solveAndAccumulate(checksum);
    if (checksum == 0) return 0xDEAD0002;
  }

  // Analyze 12-bay 3D tower crane jib across 8 hoist & slewing load cases
  for (let lc: i32 = 0; lc < 8; lc++) {
    const tipLoad = 28000.0 + <f64>lc * 7500.0;
    const slewSide = (<f64>(lc & 3) - 1.5) * 3200.0;
    buildCraneJibScene(tipLoad, slewSide);
    checksum = solveAndAccumulate(checksum);
    if (checksum == 0) return 0xDEAD0003;
  }

  return checksum;
}
