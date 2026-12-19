// Incremental Dual Simplex Linear Real Arithmetic (LRA) SMT Theory Solver
// Dutertre-de Moura exact rational Dual Simplex with infinitesimal delta-bounds,
// push/pop backtracking, Farkas conflict certificates, and theory propagation.
// Pure Wasm 1.0 MVP, zero imports, 100% deterministic & idempotent.

import { arenaReset } from "./arena";
import { deltaInit } from "./delta";
import {
  runSuite1StrictBoundaries,
  runSuite2RationalPolyhedra,
  runSuite3KleeMintyAndDegenerate,
  runSuite4IncrementalPushPop,
  runSuite5DpllTScheduling
} from "./instances";
import { propResetStats, statDpllNodes, statTheoryProps } from "./propagate";
import { ratInit, statBigOps, statRatOps } from "./rational";
import {
  simplexResetStats,
  statAssertions,
  statChecks,
  statConflicts,
  statPivots,
  statPops,
  statPushes
} from "./simplex";

@inline
function mix64(h: u64, v: u64): u64 {
  let x = h ^ (v + 0x9e3779b97f4a7c15);
  x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9;
  x = (x ^ (x >> 27)) * 0x94d049bb133111eb;
  return x ^ (x >> 31);
}

export function benchmark(): u64 {
  arenaReset();
  ratInit();
  deltaInit();
  simplexResetStats();
  propResetStats();

  let acc: u64 = 0x243f6a8885a308d3;
  acc = runSuite1StrictBoundaries(acc);
  acc = runSuite2RationalPolyhedra(acc);
  acc = runSuite3KleeMintyAndDegenerate(acc);
  acc = runSuite4IncrementalPushPop(acc);
  acc = runSuite5DpllTScheduling(acc);

  // Fold solver telemetry into final checksum
  acc = mix64(acc, statPivots);
  acc = mix64(acc, statChecks);
  acc = mix64(acc, statPushes);
  acc = mix64(acc, statPops);
  acc = mix64(acc, statConflicts);
  acc = mix64(acc, statAssertions);
  acc = mix64(acc, statTheoryProps);
  acc = mix64(acc, statDpllNodes);
  acc = mix64(acc, statRatOps);
  acc = mix64(acc, statBigOps);

  return acc;
}
