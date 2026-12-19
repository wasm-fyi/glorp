// Entrypoint for the SLP SIMD128 Vectorizer workload.
// Pure, idempotent, zero-import Wasm 2.0 core benchmark.

import "./abort";
import { discoverStoreSeeds, getSeedLane, seedCount } from "./alias";
import {
  evaluateTreeCost,
  lastOverheadCost,
  lastScalarCost,
  lastVectorCost,
  lastVectorizedNodes,
} from "./cost_model";
import { NUM_KERNELS, buildKernel, kernelIsFloat } from "./corpus";
import { applySlpTreeToIR, runDCE } from "./emitter";
import {
  MEM_SCALAR,
  MEM_VECTOR,
  executeIR,
  initMemories,
  verifyAndHashMemory,
} from "./interp";
import {
  getOp,
  hashIR,
  irLen,
  isVectorOp,
  vconstReset,
} from "./ir";
import { buildSlpTree, computeUseCounts } from "./slp_tree";

function mix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 1099511628211;
  return h;
}

export function benchmark(): u64 {
  let checksum: u64 = 14695981039346656037;
  let totalTreesVectorized: u64 = 0;
  let totalSavings: u64 = 0;
  let totalDceRemoved: u64 = 0;

  // Run 3 deterministic input/optimization rounds over all 10 real-world scalar kernels
  for (let round: i32 = 0; round < 3; round++) {
    for (let k: i32 = 0; k < NUM_KERNELS; k++) {
      vconstReset();
      buildKernel(k);
      const origCount = irLen(0);
      const isFlt = kernelIsFloat(k);

      // Prepare identical initial memories & run scalar baseline oracle
      const seed: u32 = <u32>((round + 1) * 0x1000193 ^ (k + 1) * 0x811c9dc5);
      initMemories(seed, isFlt);
      executeIR(0, MEM_SCALAR);

      // Iteratively discover consecutive 4-lane store seeds, match bottom-up SLP trees,
      // score profitability, emit SIMD128 vector IR, and run DCE until fixed point.
      let passes: i32 = 0;
      while (passes < 32) {
        const nSeeds = discoverStoreSeeds(0);
        if (nSeeds == 0) break;

        computeUseCounts(0);
        let bestSeed: i32 = -1;
        let bestSavings: i32 = 0;

        for (let si: i32 = 0; si < nSeeds; si++) {
          const s0 = getSeedLane(si, 0);
          const s1 = getSeedLane(si, 1);
          const s2 = getSeedLane(si, 2);
          const s3 = getSeedLane(si, 3);
          buildSlpTree(0, s0, s1, s2, s3);
          const savings = evaluateTreeCost();
          if (savings > bestSavings) {
            bestSavings = savings;
            bestSeed = si;
          }
        }

        if (bestSeed < 0) break;

        // Rebuild best SLP tree and lower to SIMD128 IR + DCE
        const root = buildSlpTree(
          0,
          getSeedLane(bestSeed, 0),
          getSeedLane(bestSeed, 1),
          getSeedLane(bestSeed, 2),
          getSeedLane(bestSeed, 3)
        );
        const netSavings = evaluateTreeCost();
        applySlpTreeToIR(0, 1, root);
        const removed = runDCE(1, 0);

        totalTreesVectorized++;
        totalSavings += <u64>netSavings;
        totalDceRemoved += <u64>removed;

        checksum = mix64(checksum, <u64>lastScalarCost);
        checksum = mix64(checksum, <u64>lastVectorCost);
        checksum = mix64(checksum, <u64>lastOverheadCost);
        checksum = mix64(checksum, <u64>lastVectorizedNodes);
        passes++;
      }

      // Count vector vs scalar instructions after SLP + DCE
      const finalCount = irLen(0);
      let vecInsts: i32 = 0;
      for (let i: i32 = 0; i < finalCount; i++) {
        if (isVectorOp(getOp(0, i))) vecInsts++;
      }
      // Every kernel in our suite must produce genuine simd128 vector IR
      if (vecInsts == 0) {
        unreachable();
      }

      // Execute the SLP-vectorized SIMD128 IR on MEM_VECTOR and verify bit-exact match vs MEM_SCALAR
      executeIR(0, MEM_VECTOR);
      const memHash = verifyAndHashMemory();
      const irHash = hashIR(0);

      checksum = mix64(checksum, <u64>origCount);
      checksum = mix64(checksum, <u64>finalCount);
      checksum = mix64(checksum, <u64>vecInsts);
      checksum = mix64(checksum, irHash);
      checksum = mix64(checksum, memHash);
    }
  }

  checksum = mix64(checksum, totalTreesVectorized);
  checksum = mix64(checksum, totalSavings);
  checksum = mix64(checksum, totalDceRemoved);
  return checksum;
}
