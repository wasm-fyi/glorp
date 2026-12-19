import "./abort";
import {
  NUM_RECORDS,
  NUM_WORKERS,
  arenaReset,
  gAbortsLock,
  gAbortsReadVal,
  gCommits,
  gGlobalEpoch,
  gReclaimedChecksum,
  gReclaimedNodes,
  gSafeEpoch,
} from "./arena";
import { simdPayloadDigest } from "./simd_occ";
import {
  epochAdvanceAndReclaim,
  initRecords,
  recGetBalance,
  recGetTid,
  recPtr,
  txAbort,
  txBegin,
  txCommit,
  txRead,
  txWrite,
} from "./silo";

const BAL_SCRATCH_PTR: usize = memory.data(32);

function mix64(h: u64, x: u64): u64 {
  let z = h ^ x;
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
  return z ^ (z >> 31);
}

/**
 * Pure, idempotent Silo Epoch-based OCC benchmark.
 * Interleaves 8 concurrent worker transactions across hot-spot and cold-spot
 * accounts so OCC lock-conflict aborts, read-set validation aborts, monotonic
 * TID assignments, and epoch reclamation all execute deterministically.
 */
export function benchmark(): u64 {
  arenaReset();
  const INIT_BAL: i64 = 10000;
  initRecords(INIT_BAL);

  let rng: u64 = 0x5110_0CC0_2026_1218;
  let auditSum: u64 = 0;

  // Per-worker staged transfer plan (srcIdx, dstIdx, amount)
  const srcArr = memory.data(8 * 4);
  const dstArr = memory.data(8 * 4);
  const amtArr = memory.data(8 * 8);

  for (let epochRound: i32 = 0; epochRound < 36; epochRound++) {
    // Begin 8 interleaved transactions with skewed hotspot contention (keys 0..63)
    for (let w: i32 = 0; w < NUM_WORKERS; w++) {
      txBegin(w);
      rng = rng * 6364136223846793005 + 1442695040888963407;
      const hot = (rng & 3) != 0;
      const sIdx: i32 = hot
        ? <i32>((rng >> 8) & 63)
        : <i32>((rng >> 8) & (NUM_RECORDS - 1));
      rng = rng * 6364136223846793005 + 1442695040888963407;
      let dIdx: i32 = hot
        ? <i32>((rng >> 12) & 63)
        : <i32>((rng >> 12) & (NUM_RECORDS - 1));
      if (dIdx == sIdx) dIdx = (sIdx + 1) & (NUM_RECORDS - 1);

      store<i32>(srcArr + <usize>(w << 2), sIdx);
      store<i32>(dstArr + <usize>(w << 2), dIdx);
      store<i64>(amtArr + <usize>(w << 3), <i64>(1 + ((rng >> 20) & 127)));
    }

    // Interleaved Phase A: workers 0..7 read src & an extra audit key
    for (let w: i32 = 0; w < NUM_WORKERS; w++) {
      const sIdx = load<i32>(srcArr + <usize>(w << 2));
      const dIdx = load<i32>(dstArr + <usize>(w << 2));
      const auditIdx = (sIdx + 17) & (NUM_RECORDS - 1);

      const ok1 = txRead(w, sIdx, BAL_SCRATCH_PTR);
      const ok2 = txRead(w, dIdx, BAL_SCRATCH_PTR + 8);
      const ok3 = txRead(w, auditIdx, BAL_SCRATCH_PTR + 16);
      if (!ok1 || !ok2 || !ok3) {
        txAbort(w);
        continue;
      }

      const bSrc = load<i64>(BAL_SCRATCH_PTR);
      const bDst = load<i64>(BAL_SCRATCH_PTR + 8);
      const amt = load<i64>(amtArr + <usize>(w << 3));
      auditSum += <u64>load<i64>(BAL_SCRATCH_PTR + 16);

      if (bSrc >= amt) {
        const tag = (<u64>epochRound << 32) | <u64>w;
        txWrite(w, sIdx, bSrc - amt, tag ^ <u64>sIdx, (<u64>bSrc) * 0x9E3779B9);
        txWrite(w, dIdx, bDst + amt, tag ^ <u64>dIdx, (<u64>bDst) * 0xBF58476D);
      }
    }

    // Interleaved Phase B: commit in staggered order (odd workers first, then even)
    // so overlapping read/write sets trigger genuine OCC validation aborts!
    for (let pass: i32 = 0; pass < 2; pass++) {
      for (let w: i32 = 0; w < NUM_WORKERS; w++) {
        if ((w & 1) != pass) continue;
        txCommit(w);
      }
    }

    // Periodically advance epoch & run safe reclamation
    if ((epochRound & 1) == 1) {
      epochAdvanceAndReclaim();
    }
  }

  // Final epoch flush to reclaim remaining safe retired nodes
  epochAdvanceAndReclaim();
  epochAdvanceAndReclaim();

  // Verify strict serializability invariant: total balance across all accounts is conserved!
  let totalBalance: i64 = 0;
  let tableHash: u64 = 0xCBF29CE484222325;
  for (let i: i32 = 0; i < NUM_RECORDS; i++) {
    const bal = recGetBalance(i);
    totalBalance += bal;
    const tid = recGetTid(i);
    const dig = simdPayloadDigest(recPtr(i) + 16);
    tableHash = mix64(tableHash, tid ^ (<u64>bal * 0x9E3779B97F4A7C15) ^ <u64>dig);
  }

  const expectedTotal: i64 = <i64>NUM_RECORDS * INIT_BAL;
  if (totalBalance != expectedTotal) unreachable();

  let h = tableHash;
  h = mix64(h, <u64>totalBalance);
  h = mix64(h, (<u64>gCommits << 32) | <u64>gAbortsReadVal);
  h = mix64(h, (<u64>gAbortsLock << 32) | <u64>gReclaimedNodes);
  h = mix64(h, (gGlobalEpoch << 32) | gSafeEpoch);
  h = mix64(h, gReclaimedChecksum ^ auditSum);
  return h;
}
