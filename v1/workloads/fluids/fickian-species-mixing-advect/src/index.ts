import { PTR_A, PTR_B, buildSolenoidalVelocity, initSpeciesPlumes } from "./grid";
import { stepAdvectDiffuseReact } from "./solver";
import {
  fnv1a64,
  gFieldHash,
  gMass0,
  gMass1,
  gMass2,
  gMass3,
  gMinVal,
  gVar3,
  hashF64,
  summarizeSpecies,
} from "./diagnostics";

export function benchmark(): u64 {
  let h: u64 = 14695981039346656037;

  for (let mode: i32 = 0; mode < 2; mode++) {
    let curr: usize = PTR_A;
    let next: usize = PTR_B;
    initSpeciesPlumes(curr, mode);
    summarizeSpecies(curr);
    const initA: f64 = gMass0 + gMass2;
    const initB: f64 = gMass1 + gMass2;
    const init3: f64 = gMass3;
    let prevVar3: f64 = gVar3;

    const dt: f64 = 0.004;
    const reactRate: f64 = mode == 0 ? 1.8 : 2.5;

    for (let step: i32 = 0; step < 90; step++) {
      const t: f64 = <f64>step * dt;
      buildSolenoidalVelocity(t, mode);
      stepAdvectDiffuseReact(curr, next, dt, reactRate);
      const tmp: usize = curr;
      curr = next;
      next = tmp;

      if ((step % 30) == 29) {
        summarizeSpecies(curr);
        if (gVar3 > prevVar3 + 1e-9) {
          return 0xDEAD0100 | <u64>mode;
        }
        prevVar3 = gVar3;
        h = hashF64(h, gVar3, 1e8);
        h = hashF64(h, gMass2, 1e8);
      }
    }

    summarizeSpecies(curr);
    if (gMinVal < -1e-12) {
      return 0xDEAD0200 | <u64>mode;
    }

    // Verify passive tracer mass conservation and stoichiometric (A+P), (B+P) conservation
    const errA: f64 = Math.abs((gMass0 + gMass2) - initA);
    const errB: f64 = Math.abs((gMass1 + gMass2) - initB);
    const err3: f64 = Math.abs(gMass3 - init3);
    if (errA > 1e-8 || errB > 1e-8 || err3 > 1e-8) {
      return 0xDEAD0300 | <u64>mode;
    }

    h = fnv1a64(h, gFieldHash);
    h = hashF64(h, gMass0, 1e8);
    h = hashF64(h, gMass1, 1e8);
    h = hashF64(h, gMass2, 1e8);
    h = hashF64(h, gVar3, 1e8);
  }

  return h;
}
