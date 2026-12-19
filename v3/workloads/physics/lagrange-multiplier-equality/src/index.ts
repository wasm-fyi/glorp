import "./abort";
import { LAMBDA_PTR, bodyF64 } from "./arena";
import {
  assembleSparseSkylineSystem,
  buildConstraintJacobians,
  updateWorldInertia,
} from "./jacobian";
import {
  factorSkylineLDLT,
  integrateConstrainedStep,
  solveSkylineLDLT,
} from "./ldlt_solver";
import {
  buildBridgeLadderScene,
  buildHexapodTrussScene,
  gCounts,
} from "./scene";

function mix64(h: u64, x: u64): u64 {
  let z = h ^ x;
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
  return z ^ (z >> 31);
}

function quantize(v: f64, scale: f64): i64 {
  const s = v * scale;
  return <i64>(s >= 0.0 ? s + 0.5 : s - 0.5);
}

function runScenario(steps: i32, dt: f64, acc: u64): u64 {
  let h = acc;
  for (let s: i32 = 0; s < steps; s++) {
    updateWorldInertia();
    const maxPhi = buildConstraintJacobians(dt);
    const bandSize = assembleSparseSkylineSystem();
    const flops = factorSkylineLDLT();
    const tcTag = solveSkylineLDLT();
    const ke = integrateConstrainedStep(dt);

    if ((s & 3) == 3 || s == steps - 1) {
      h = mix64(h, <u64>bandSize);
      h = mix64(h, <u64>flops);
      h = mix64(h, <u64>tcTag);
      h = mix64(h, <u64>quantize(maxPhi, 1e6));
      h = mix64(h, <u64>quantize(ke, 1e4));
    }
  }

  for (let b: i32 = 0; b < gCounts.bodies; b++) {
    h = mix64(h, <u64>quantize(bodyF64(b, 0), 1e5));
    h = mix64(h, <u64>quantize(bodyF64(b, 1), 1e5));
    h = mix64(h, <u64>quantize(bodyF64(b, 2), 1e5));
  }
  for (let r: i32 = 0; r < gCounts.rows; r++) {
    h = mix64(h, <u64>quantize(load<f64>(LAMBDA_PTR + <usize>(r << 3)), 1e4));
  }
  return h;
}

export function benchmark(): u64 {
  let acc: u64 = 0xCBF29CE484222325;

  buildHexapodTrussScene();
  acc = runScenario(24, 1.0 / 120.0, acc);

  buildBridgeLadderScene();
  acc = runScenario(24, 1.0 / 120.0, acc);

  return acc;
}
