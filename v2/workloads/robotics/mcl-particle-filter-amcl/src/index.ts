import "./abort";
import { buildOfficeFloorplanAndLikelihood, simulateLidarScan } from "./floorplan";
import {
  FastRng,
  estimateWeightedPose,
  initGlobalParticles,
  kldResample,
  measurementUpdateSimd,
  motionUpdate,
  wrapAngle,
} from "./amcl";

@inline
function mix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 1099511628211;
  return h ^ (h >> 33);
}

@inline
function quantMix(h: u64, val: f32, scale: f32): u64 {
  let s = val * scale;
  if (s > 2147483000.0) s = 2147483000.0;
  else if (s < -2147483000.0) s = -2147483000.0;
  const q = <i32>s;
  return mix64(h, <u64>(<u32>q));
}

export function benchmark(): u64 {
  buildOfficeFloorplanAndLikelihood();

  // Initialize 2000-particle pool uniformly across entire 25.6m x 25.6m floorplan
  let activeCount = initGlobalParticles(0x414D434C50415254);
  const rng = new FastRng(0x9E3779B97F4A7C15);

  // True robot pose navigating through hallway & doorway into central room
  let rx: f32 = 5.4;
  let ry: f32 = 12.2;
  let rth: f32 = 0.15;

  let hash: u64 = 14695981039346656037;
  const numSteps: i32 = 24;

  for (let step: i32 = 0; step < numSteps; step++) {
    // Smooth corridor -> doorway turn -> central room path
    const dRot1: f32 = (step >= 7 && step <= 12) ? <f32>-0.11 : <f32>0.03;
    const dTrans: f32 = 0.42;
    const dRot2: f32 = (step >= 16) ? <f32>0.08 : <f32>0.01;

    rx += dTrans * Mathf.cos(rth + dRot1);
    ry += dTrans * Mathf.sin(rth + dRot1);
    rth = wrapAngle(rth + dRot1 + dRot2);

    simulateLidarScan(rx, ry, rth, 0x123456789ABCDEF0 + <u64>step * 97);

    motionUpdate(activeCount, dRot1, dTrans, dRot2, rng);

    // Gentle tempering during initial global localization, sharper once localized
    const temper: f32 = (step < 4) ? <f32>0.25 : ((step < 8) ? <f32>0.55 : <f32>0.85);
    measurementUpdateSimd(activeCount, temper);

    const est = estimateWeightedPose(activeCount);
    activeCount = kldResample(activeCount, rng);

    hash = mix64(hash, <u64>activeCount);
    hash = quantMix(hash, est.x, 10000.0);
    hash = quantMix(hash, est.y, 10000.0);
    hash = quantMix(hash, est.th, 10000.0);
  }

  // Verify KLD-AMCL converged globally from 2000 particles onto true robot pose
  const finalEst = estimateWeightedPose(activeCount);
  const dx = finalEst.x - rx;
  const dy = finalEst.y - ry;
  const posErr = Mathf.sqrt(dx * dx + dy * dy);
  const angErr = Mathf.abs(wrapAngle(finalEst.th - rth));

  if (posErr > <f32>0.65 || angErr > <f32>0.25 || activeCount > 800) {
    return 0xDEAD0001 ^ <u64>(<i32>(posErr * 1000.0));
  }

  return hash;
}
