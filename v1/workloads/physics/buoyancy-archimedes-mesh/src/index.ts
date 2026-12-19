import {
  bodyMass,
  bodyPx, bodyPy, bodyPz,
  bodyQx, bodyQy, bodyQz,
  bodyVx, bodyVz,
  buildBoxBarge,
  buildVHullVessel,
  setBodyPose,
} from "./hull_mesh";
import {
  FLUID_RHO,
  GRAVITY,
  addExternalThrustX,
  evaluateArchimedesAndDrag,
  resCobZ,
  resDragPower,
  resForceZ,
  resSubmergedArea,
  resSubmergedVolume,
  stepRigidHull,
} from "./buoyancy";

function mix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 1099511628211;
  h ^= h >> 33;
  h *= 0xff51afd7ed558ccd;
  h ^= h >> 33;
  return h;
}

function quantizeF64(x: f64, scale: f64): u64 {
  const q = i64(Math.round(x * scale));
  return u64(q);
}

// Analytical Archimedes check: 4m x 2m x 1.2m box barge of mass 3690 kg in 1025 kg/m^3 seawater
// Equilibrium draft = 3690 / (1025 * 4 * 2) = 0.45 m, so center Z = 0.6 - 0.45 = +0.15 m
function verifyArchimedesBox(): bool {
  buildBoxBarge(4.0, 2.0, 1.2, 3690.0);
  setBodyPose(0.0, 0.0, 0.15, 0.0, 0.0, 0.0);
  evaluateArchimedesAndDrag(0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0);
  const expectedVol = 3690.0 / FLUID_RHO; // 3.6 m^3
  if (Math.abs(resSubmergedVolume - expectedVol) > 1e-6) return false;
  if (Math.abs(resForceZ) > 1e-4) return false;
  if (Math.abs(resCobZ - (-0.225)) > 1e-6) return false;
  return true;
}

export function benchmark(): u64 {
  if (!verifyArchimedesBox()) {
    return 0xDEAD000400000001;
  }

  let h: u64 = 14695981039346656037;

  // 1. Box barge heave/pitch drop into oblique swell
  buildBoxBarge(6.0, 2.4, 1.4, 6200.0);
  setBodyPose(0.0, 0.0, 0.55, 0.0, 0.08, -0.06);

  const dt: f64 = 0.015;
  for (let s = 0; s < 160; s++) {
    const t = f64(s) * dt;
    const waveZ = 0.22 * Math.sin(1.4 * t + 0.3 * bodyPx);
    const slopeX = 0.14 * Math.cos(1.4 * t + 0.3 * bodyPx);
    const slopeY = 0.09 * Math.sin(1.1 * t + 0.2 * bodyPy);
    const invN = 1.0 / Math.sqrt(slopeX * slopeX + slopeY * slopeY + 1.0);

    evaluateArchimedesAndDrag(
      bodyPx, bodyPy, waveZ, -slopeX * invN, -slopeY * invN, invN,
      0.65, 0.15, 0.22 * 1.4 * Math.cos(1.4 * t)
    );
    stepRigidHull(dt);
  }
  h = mix64(h, quantizeF64(bodyPz, 100000.0));
  h = mix64(h, quantizeF64(bodyQx, 100000.0));
  h = mix64(h, quantizeF64(bodyQy, 100000.0));
  h = mix64(h, quantizeF64(resSubmergedVolume, 100000.0));
  h = mix64(h, quantizeF64(resDragPower, 100.0));

  // 2. Faceted V-hull vessel seakeeping run with forward surge and cross-swell
  buildVHullVessel(8.5, 2.6, 1.5, 4800.0);
  setBodyPose(0.0, 0.0, 0.25, 3.2, 0.11, 0.05);

  for (let s = 0; s < 220; s++) {
    const t = f64(s) * dt;
    const kWave = 0.28;
    const phase = kWave * bodyPx + 0.15 * bodyPy - 1.8 * t;
    const waveZ = 0.26 * Math.sin(phase);
    const slopeX = 0.26 * kWave * Math.cos(phase);
    const slopeY = 0.26 * 0.15 * Math.cos(phase);
    const invN = 1.0 / Math.sqrt(slopeX * slopeX + slopeY * slopeY + 1.0);

    evaluateArchimedesAndDrag(
      bodyPx, bodyPy, waveZ, -slopeX * invN, -slopeY * invN, invN,
      -0.35, 0.25, -0.26 * 1.8 * Math.cos(phase)
    );
    addExternalThrustX(1850.0);
    stepRigidHull(dt);
    if ((s & 15) == 0) {
      h = mix64(h, quantizeF64(resSubmergedVolume, 10000.0));
      h = mix64(h, quantizeF64(resCobZ, 10000.0));
    }
  }

  h = mix64(h, quantizeF64(bodyPx, 10000.0));
  h = mix64(h, quantizeF64(bodyPy, 10000.0));
  h = mix64(h, quantizeF64(bodyPz, 10000.0));
  h = mix64(h, quantizeF64(bodyVx, 10000.0));
  h = mix64(h, quantizeF64(bodyVz, 10000.0));
  h = mix64(h, quantizeF64(bodyQx, 100000.0));
  h = mix64(h, quantizeF64(bodyQy, 100000.0));
  h = mix64(h, quantizeF64(bodyQz, 100000.0));
  h = mix64(h, quantizeF64(resSubmergedArea, 10000.0));
  h = mix64(h, quantizeF64(GRAVITY * bodyMass * 0.001, 1000.0));

  return h;
}
