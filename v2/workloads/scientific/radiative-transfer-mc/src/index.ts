import "./abort";
import {
  ANGLE_REFL_BUF,
  ANGLE_TRANS_BUF,
  ABSORB_BUF,
  FLUENCE_BUF,
  NUM_VOXELS,
  buildMedium,
} from "./medium";
import { TransportSummary, tracePhotons } from "./photon";
import { Rng } from "./rng";

@inline
function fnvMix(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

@inline
function quantizeF64(val: f64, scale: f64): u64 {
  let s = val * scale;
  if (s > 9.0e15) s = 9.0e15;
  if (s < -9.0e15) s = -9.0e15;
  return <u64>(<i64>Math.round(s));
}

function runScenario(scenario: i32, sourceMode: i32, numPhotons: i32, seed: u64, digestIn: u64): u64 {
  buildMedium(scenario);
  const rng = new Rng(seed);
  const summary = new TransportSummary();

  tracePhotons(numPhotons, sourceMode, rng, summary);

  // Energy conservation check: Absorbed + Reflected + Transmitted + Leaked == Launched
  const accounted =
    summary.totalAbsorbedCollision +
    summary.totalReflected +
    summary.totalTransmitted +
    summary.totalLeaked;
  const relErr = Math.abs(accounted - summary.totalLaunched) / summary.totalLaunched;
  if (relErr > 0.025) return 0xDEAD0001;

  // Track-length absorption estimator must agree closely with collision absorption estimator
  const tlDiff =
    Math.abs(summary.totalAbsorbedTrackLen - summary.totalAbsorbedCollision) /
    summary.totalLaunched;
  if (tlDiff > 0.03) return 0xDEAD0002;

  let h = digestIn;
  h = fnvMix(h, quantizeF64(summary.totalAbsorbedCollision, 1e4));
  h = fnvMix(h, quantizeF64(summary.totalAbsorbedTrackLen, 1e4));
  h = fnvMix(h, quantizeF64(summary.totalReflected, 1e4));
  h = fnvMix(h, quantizeF64(summary.totalTransmitted, 1e4));
  h = fnvMix(h, quantizeF64(summary.totalLeaked, 1e4));
  h = fnvMix(h, summary.totalCollisions);
  h = fnvMix(h, summary.totalVoxelSteps);

  for (let b: i32 = 0; b < 16; b++) {
    h = fnvMix(h, quantizeF64(load<f64>(ANGLE_REFL_BUF + <usize>(b * 8)), 1e4));
    h = fnvMix(h, quantizeF64(load<f64>(ANGLE_TRANS_BUF + <usize>(b * 8)), 1e4));
  }

  for (let v: i32 = 0; v < NUM_VOXELS; v += 8) {
    h = fnvMix(h, quantizeF64(load<f64>(FLUENCE_BUF + <usize>(v * 8)), 1e3));
    h = fnvMix(h, quantizeF64(load<f64>(ABSORB_BUF + <usize>(v * 8)), 1e3));
  }

  return h;
}

export function benchmark(): u64 {
  let h: u64 = 14695981039346656037;

  // Scenario 0: Collimated pencil beam into layered tissue/cloud slab with dense inclusion
  h = runScenario(0, 0, 12000, 0x5241444941544956, h);
  if ((h >> 16) == 0xDEAD) return h;

  // Scenario 1: Isotropic point source in heterogeneous Gaussian plume with backward-scattering pockets
  h = runScenario(1, 1, 10000, 0x48454E5945594732, h);

  return h;
}
