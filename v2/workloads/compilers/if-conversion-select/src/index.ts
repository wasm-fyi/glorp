import {
  evalCFG,
  getBlkInst,
  getBlkInstCnt,
  getInstImm0,
  getInstOp,
  isBlkAlive,
  numBlocks,
} from "./cfg";
import { buildCase } from "./corpus";
import {
  resetIfConvStats,
  runIfConversion,
  totalBlockedPredictable,
  totalBlockedUnsafe,
  totalConvertedDiamonds,
  totalConvertedTriangles,
  totalSelectsInserted,
} from "./ifconv";

@inline
function fnv64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

@inline
function nextRng(s: u64): u64 {
  s += 0x9e3779b97f4a7c15;
  let z: u64 = s;
  z = (z ^ (z >>> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >>> 27)) * 0x94d049bb133111eb;
  return z ^ (z >>> 31);
}

export function benchmark(): u64 {
  resetIfConvStats();
  let h: u64 = 14695981039346656037;
  let rng: u64 = 0x123456789abcdef0;

  for (let round: i32 = 0; round < 24; round++) {
    for (let kind: i32 = 0; kind < 6; kind++) {
      buildCase(kind, round * 7 + kind);

      // Sample deterministic test inputs before if-conversion
      const t0: i32 = <i32>(rng & 255) - 128;
      rng = nextRng(rng);
      // Include a1 == 0 on some rounds to test guarded OP_DIV safety!
      const t1: i32 = (round & 3) == 0 ? 0 : (<i32>(rng & 63) - 31);
      rng = nextRng(rng);
      const t2: i32 = <i32>(rng & 127) - 64;
      rng = nextRng(rng);
      const t3: i32 = <i32>(rng & 127) - 64;
      rng = nextRng(rng);

      const before0: i64 = evalCFG(t0, t1, t2, t3);
      const before1: i64 = evalCFG(t0 + 17, t1 == 0 ? 3 : -t1, t2 ^ 5, t3 + 1);

      const conv: i32 = runIfConversion();

      // Safety checks: unsafe cases (kind 2, 3) & predictable (kind 4) must NOT convert
      if ((kind == 2 || kind == 3 || kind == 4) && conv != 0) {
        return 0xDEAD1000 | <u64>kind;
      }
      if ((kind == 0 || kind == 1 || kind == 5) && conv == 0) {
        return 0xDEAD2000 | (<u64>round << 8) | <u64>kind;
      }

      const after0: i64 = evalCFG(t0, t1, t2, t3);
      const after1: i64 = evalCFG(t0 + 17, t1 == 0 ? 3 : -t1, t2 ^ 5, t3 + 1);

      if (before0 != after0 || before1 != after1) {
        return 0xDEAD3000 | <u64>kind;
      }

      h = fnv64(h, <u64>after0);
      h = fnv64(h, <u64>after1);
      h = fnv64(h, <u64><u32>conv);

      for (let b: i32 = 0; b < numBlocks; b++) {
        if (!isBlkAlive(b)) continue;
        const cnt: i32 = getBlkInstCnt(b);
        h = fnv64(h, <u64><u32>cnt);
        for (let ii: i32 = 0; ii < cnt; ii++) {
          const id: i32 = getBlkInst(b, ii);
          h = fnv64(h, <u64><u32>getInstOp(id));
          h = fnv64(h, <u64><u32>getInstImm0(id));
        }
      }
    }
  }

  h = fnv64(h, <u64><u32>totalConvertedDiamonds);
  h = fnv64(h, <u64><u32>totalConvertedTriangles);
  h = fnv64(h, <u64><u32>totalBlockedUnsafe);
  h = fnv64(h, <u64><u32>totalBlockedPredictable);
  h = fnv64(h, <u64><u32>totalSelectsInserted);
  return h;
}
