import "./abort";
import {
  KIND_BI_DIFF,
  KIND_BI_SAME,
  KIND_TRIMOL_2X_Y,
  KIND_UNI,
  KIND_ZERO,
  NetworkBuilder,
  runGillespieSsa,
} from "./network";

function mix64(h: u64, x: u64): u64 {
  let z = h ^ x;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

/**
 * Builds an 8-compartment coupled Brusselator + Schlogl bistable spatial
 * reaction-diffusion network (24 species, 64 reactions).
 */
function setupSpatialBrusselatorSchlogl(nb: NetworkBuilder): void {
  const C: i32 = 8;
  nb.reset(C * 3);

  for (let c: i32 = 0; c < C; c++) {
    const x = c * 3;
    const y = c * 3 + 1;
    const z = c * 3 + 2;

    nb.setSpecies(x, 60 + (c & 3) * 10);
    nb.setSpecies(y, 140 - (c & 1) * 20);
    nb.setSpecies(z, (c & 1) == 0 ? 15 : 85);

    // Brusselator oscillator (X, Y)
    nb.addReaction(KIND_ZERO, -1, -1, 45.0, x, 1); // -> X
    nb.addReaction(KIND_TRIMOL_2X_Y, x, y, 0.00018, x, 1, y, -1); // 2X + Y -> 3X
    nb.addReaction(KIND_UNI, x, -1, 2.6, x, -1, y, 1); // X -> Y
    nb.addReaction(KIND_UNI, x, -1, 1.0, x, -1); // X -> 0

    // Schlogl bistable switch (Z)
    nb.addReaction(KIND_BI_SAME, z, -1, 0.032, z, 1); // 2Z -> 3Z
    nb.addReaction(KIND_UNI, z, -1, 1.85, z, -1); // Z -> 0
    nb.addReaction(KIND_ZERO, -1, -1, 32.0, z, 1); // -> Z

    // Diffusive hopping between adjacent compartments
    const nextX = ((c + 1) % C) * 3;
    nb.addReaction(KIND_UNI, x, -1, 0.35, x, -1, nextX, 1);
  }
  nb.buildDependencies();
}

/**
 * Builds a 3-tier MAPK enzymatic phosphorylation cascade (10 species, 14 reactions).
 */
function setupMapkCascade(nb: NetworkBuilder): void {
  // Species: 0=Signal, 1=MAPKKK, 2=MAPKKK*, 3=MAPKK, 4=MAPKK-P, 5=MAPKK-PP,
  //          6=MAPK, 7=MAPK-P, 8=MAPK-PP, 9=Phosphatase
  nb.reset(10);
  nb.setSpecies(0, 40);
  nb.setSpecies(1, 120);
  nb.setSpecies(2, 5);
  nb.setSpecies(3, 180);
  nb.setSpecies(4, 10);
  nb.setSpecies(5, 2);
  nb.setSpecies(6, 240);
  nb.setSpecies(7, 8);
  nb.setSpecies(8, 0);
  nb.setSpecies(9, 45);

  nb.addReaction(KIND_BI_DIFF, 0, 1, 0.015, 1, -1, 2, 1);
  nb.addReaction(KIND_UNI, 2, -1, 0.25, 2, -1, 1, 1);
  nb.addReaction(KIND_BI_DIFF, 2, 3, 0.02, 3, -1, 4, 1);
  nb.addReaction(KIND_BI_DIFF, 2, 4, 0.02, 4, -1, 5, 1);
  nb.addReaction(KIND_BI_DIFF, 9, 4, 0.008, 4, -1, 3, 1);
  nb.addReaction(KIND_BI_DIFF, 9, 5, 0.008, 5, -1, 4, 1);
  nb.addReaction(KIND_BI_DIFF, 5, 6, 0.025, 6, -1, 7, 1);
  nb.addReaction(KIND_BI_DIFF, 5, 7, 0.025, 7, -1, 8, 1);
  nb.addReaction(KIND_BI_DIFF, 9, 7, 0.007, 7, -1, 6, 1);
  nb.addReaction(KIND_BI_DIFF, 9, 8, 0.007, 8, -1, 7, 1);
  // Negative feedback from MAPK-PP (8) on Signal (0) + turnover
  nb.addReaction(KIND_BI_DIFF, 8, 0, 0.002, 0, -1);
  nb.addReaction(KIND_ZERO, -1, -1, 4.0, 0, 1);

  nb.buildDependencies();
}

export function benchmark(): u64 {
  const nb = new NetworkBuilder();
  let acc: u64 = 14695981039346656037;

  // Ensemble 1: 4 stochastic realizations of 8-compartment Brusselator+Schlogl
  for (let rep: i32 = 0; rep < 4; rep++) {
    setupSpatialBrusselatorSchlogl(nb);
    const st = runGillespieSsa(
      nb.nSpecies,
      nb.nRxns,
      4500,
      20.0,
      0x47494c00 + <u64>rep * 0x9e37
    );
    if (st.eventsFired < 1000) unreachable();
    acc = mix64(acc, st.hashAcc);
  }

  // Ensemble 2: 3 realizations of MAPK enzymatic phosphorylation cascade
  for (let rep: i32 = 0; rep < 3; rep++) {
    setupMapkCascade(nb);
    const st = runGillespieSsa(
      nb.nSpecies,
      nb.nRxns,
      3000,
      40.0,
      0x4d41504b + <u64>rep * 0x517c
    );
    if (st.eventsFired < 500) unreachable();
    acc = mix64(acc, st.hashAcc);
  }

  return acc;
}
