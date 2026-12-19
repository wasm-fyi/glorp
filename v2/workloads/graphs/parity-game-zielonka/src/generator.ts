import { arenaReset, arenaSetVertex, arenaAddEdge, arenaFinalize } from "./arena";

function splitmix64(state: u64): u64 {
  let z: u64 = state + 0x9e3779b97f4a7c15;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

// 1. Friedmann-style recursive ladder parity game (exercises deep Zielonka attractors)
export function buildLadderGame(levels: i32, seed: u64): void {
  // Each level has 5 vertices -> up to 35 levels -> 175 vertices
  const n = levels * 5;
  arenaReset(n);
  let rng = seed;

  for (let i: i32 = 0; i < levels; i++) {
    const b = i * 5;
    const par = i & 1;
    // Decider, bridge, gate, trap, and reset nodes
    arenaSetVertex(b + 0, par, 2 * i + 2);
    arenaSetVertex(b + 1, 1 - par, 2 * i + 1);
    arenaSetVertex(b + 2, par, (i % 3 == 0) ? (2 * i + 3) : (2 * i));
    arenaSetVertex(b + 3, 1 - par, (2 * i) % 19);
    arenaSetVertex(b + 4, par, (i + 1) & 1);

    arenaAddEdge(b + 0, b + 1);
    arenaAddEdge(b + 0, b + 2);
    arenaAddEdge(b + 1, b + 3);
    arenaAddEdge(b + 1, b + 4);
    arenaAddEdge(b + 2, b + 0);
    arenaAddEdge(b + 3, b + 2);
    arenaAddEdge(b + 4, b + 1);

    if (i + 1 < levels) {
      const nb = (i + 1) * 5;
      arenaAddEdge(b + 2, nb + 0);
      arenaAddEdge(b + 3, nb + 1);
      arenaAddEdge(b + 4, nb + 2);
    }
    if (i > 0) {
      const pb = (i - 1) * 5;
      arenaAddEdge(b + 1, pb + 0);
      rng = splitmix64(rng);
      if ((rng & 3) == 0) {
        arenaAddEdge(b + 3, pb + 4);
      }
    }
  }
  arenaFinalize();
}

// 2. Reactive arbiter synthesis parity arena (requests, grants, fairness priorities)
export function buildArbiterGame(clients: i32, phases: i32, seed: u64): void {
  const n = clients * phases * 2;
  arenaReset(n);
  let rng = seed;

  for (let v: i32 = 0; v < n; v++) {
    rng = splitmix64(rng);
    const owner = (v & 1) ^ <i32>((rng >> 4) & 1);
    const prio = <i32>(rng % 14);
    arenaSetVertex(v, owner, prio);
  }

  for (let c: i32 = 0; c < clients; c++) {
    for (let ph: i32 = 0; ph < phases; ph++) {
      const u0 = (c * phases + ph) * 2;
      const u1 = u0 + 1;
      const nextPh = (ph + 1) % phases;
      const v0 = (c * phases + nextPh) * 2;
      const v1 = v0 + 1;
      const nextC = ((c + 1) % clients) * phases * 2 + ph * 2;

      arenaAddEdge(u0, u1);
      arenaAddEdge(u0, v0);
      arenaAddEdge(u1, v1);
      arenaAddEdge(u1, nextC);
      rng = splitmix64(rng);
      const jump = <i32>(rng % <u64>n);
      arenaAddEdge(u0, jump);
    }
  }
  arenaFinalize();
}

// 3. Random parity game with controlled priority density and branching factor
export function buildRandomParityGame(numV: i32, numPrios: i32, avgOutDeg: i32, seed: u64): void {
  arenaReset(numV);
  let rng = seed;

  for (let v: i32 = 0; v < numV; v++) {
    rng = splitmix64(rng);
    const owner = <i32>(rng & 1);
    rng = splitmix64(rng);
    const prio = <i32>(rng % <u64>numPrios);
    arenaSetVertex(v, owner, prio);
  }

  for (let u: i32 = 0; u < numV; u++) {
    // Ring backbone ensures strong connectivity components
    arenaAddEdge(u, (u + 1) % numV);
    for (let k: i32 = 1; k < avgOutDeg; k++) {
      rng = splitmix64(rng);
      const v = <i32>(rng % <u64>numV);
      arenaAddEdge(u, v);
    }
  }
  arenaFinalize();
}
