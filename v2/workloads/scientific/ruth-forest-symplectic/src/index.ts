import "./abort";
import {
  BODY_POS_BUF,
  BODY_VEL_BUF,
  N_BODIES,
  N_OSC,
  OSC_P_BUF,
  OSC_Q_BUF,
  initOscillators,
  initPlanetarySystem,
  oscillatorHamiltonian,
  planetKeplerAandE,
  planetaryAngularMomentumNorm,
  planetaryEnergy,
  stepForestRuthBodies,
  stepForestRuthOscillators,
} from "./integrator";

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

export function benchmark(): u64 {
  let h: u64 = 14695981039346656037;

  // 1. Coupled FPU-beta anharmonic oscillator lattice (2000 steps, dt = 0.025)
  initOscillators();
  const hOsc0 = oscillatorHamiltonian();
  for (let step: i32 = 0; step < 2000; step++) {
    stepForestRuthOscillators(0.025);
    if ((step & 255) == 255) {
      const hCur = oscillatorHamiltonian();
      if (Math.abs(hCur - hOsc0) / hOsc0 > 1e-7) return 0xDEAD0001;
      h = fnvMix(h, quantizeF64(hCur, 1e10));
    }
  }
  for (let i: i32 = 0; i < N_OSC; i++) {
    h = fnvMix(h, quantizeF64(load<f64>(OSC_Q_BUF + <usize>(i * 8)), 1e8));
    h = fnvMix(h, quantizeF64(load<f64>(OSC_P_BUF + <usize>(i * 8)), 1e8));
  }

  // 2. Resonant Planetary N-Body System (6000 steps, dt = 0.015 yr = 90 yr)
  initPlanetarySystem();
  const ePlan0 = planetaryEnergy();
  const lPlan0 = planetaryAngularMomentumNorm();

  for (let step: i32 = 0; step < 6000; step++) {
    stepForestRuthBodies(0.015);
    if ((step & 511) == 511) {
      const eCur = planetaryEnergy();
      const lCur = planetaryAngularMomentumNorm();
      if (Math.abs(eCur - ePlan0) / Math.abs(ePlan0) > 1e-7) return 0xDEAD0002;
      if (Math.abs(lCur - lPlan0) / lPlan0 > 1e-10) return 0xDEAD0003;
      h = fnvMix(h, quantizeF64(eCur, 1e10));
      for (let b: i32 = 1; b < N_BODIES; b++) {
        h = fnvMix(h, quantizeF64(planetKeplerAandE(b), 1e7));
      }
    }
  }

  for (let b: i32 = 0; b < N_BODIES; b++) {
    const off = <usize>(b * 32);
    h = fnvMix(h, quantizeF64(load<f64>(BODY_POS_BUF + off), 1e8));
    h = fnvMix(h, quantizeF64(load<f64>(BODY_POS_BUF + off + 8), 1e8));
    h = fnvMix(h, quantizeF64(load<f64>(BODY_POS_BUF + off + 16), 1e8));
    h = fnvMix(h, quantizeF64(load<f64>(BODY_VEL_BUF + off), 1e8));
    h = fnvMix(h, quantizeF64(load<f64>(BODY_VEL_BUF + off + 8), 1e8));
    h = fnvMix(h, quantizeF64(load<f64>(BODY_VEL_BUF + off + 16), 1e8));
  }

  return h;
}
