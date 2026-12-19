import "./abort";
import { bsPopcount, bsHash } from "./simd_bitset";
import { gNumV, gNumE } from "./arena";
import { resetAttractorStats, gAttractorCalls, gAttractorPops, verifyWinningPartition } from "./attractor";
import { resetZielonkaStats, gRecursiveCalls, gSingleParityPrunes, solveParityGame } from "./zielonka";
import { buildLadderGame, buildArbiterGame, buildRandomParityGame } from "./generator";

const gW0Ptr: usize = memory.data(64);
const gW1Ptr: usize = memory.data(64);

function mixHash(h: u64, x: u64): u64 {
  let z = h ^ x;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

export function benchmark(): u64 {
  let acc: u64 = 0x5A49454C4F4E4B41; // "ZIELONKA"
  resetAttractorStats();
  resetZielonkaStats();

  // Suite of 10 parity games across ladders, reactive arbiters, and random arenas
  for (let c: i32 = 0; c < 10; c++) {
    if (c < 3) {
      buildLadderGame(10 + c * 4, 0x123456789ABCDEF0 + <u64>c * 0x9e3779b97f4a7c15);
    } else if (c < 6) {
      buildArbiterGame(6 + c, 12, 0xCAFEBABE11223344 + <u64>c * 0x517cc1b727220a95);
    } else {
      const nv = 180 + (c - 6) * 64;
      const np = 8 + (c - 6) * 4;
      buildRandomParityGame(nv, np, 4, 0xDEADBEEF99887766 + <u64>c * 0x9e3779b97f4a7c15);
    }

    solveParityGame(gW0Ptr, gW1Ptr);
    const valid = verifyWinningPartition(gW0Ptr, gW1Ptr);

    const c0 = bsPopcount(gW0Ptr);
    const c1 = bsPopcount(gW1Ptr);

    acc = mixHash(acc, (<u64>gNumV << 32) | <u64>gNumE);
    acc = mixHash(acc, (<u64>c0 << 32) | <u64>c1);
    acc = mixHash(acc, valid ? 1 : 0);
    acc = bsHash(gW0Ptr, acc);
    acc = bsHash(gW1Ptr, acc ^ 0x5555555555555555);
  }

  acc = mixHash(acc, gRecursiveCalls);
  acc = mixHash(acc, gSingleParityPrunes);
  acc = mixHash(acc, gAttractorCalls);
  acc = mixHash(acc, gAttractorPops);
  return acc;
}
