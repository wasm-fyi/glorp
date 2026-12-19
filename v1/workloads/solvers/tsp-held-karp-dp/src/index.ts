import "./abort";
import { generateAsymmetricTsp } from "./instances";
import { bruteForceExactTsp, lastTransitions, solveHeldKarp, TOUR_PTR, verifyTour } from "./held_karp";

@inline
function fnv1a64u64(h: u64, v: u64): u64 {
  let x = v;
  for (let i: i32 = 0; i < 8; i++) {
    h ^= (x & 0xff);
    h *= 1099511628211;
    x >>= 8;
  }
  return h;
}

export function benchmark(): u64 {
  let h: u64 = 14695981039346656037;

  for (let idx: i32 = 0; idx < 4; idx++) {
    let n: i32 = 10;
    let scale: i32 = 4;
    let seed: u64 = 0x1122334455667788;
    if (idx == 1) {
      n = 14; scale = 6; seed = 0x2233445566778899;
    } else if (idx == 2) {
      n = 16; scale = 8; seed = 0x33445566778899aa;
    } else if (idx == 3) {
      n = 18; scale = 10; seed = 0x445566778899aabb;
    }

    generateAsymmetricTsp(n, seed, scale);
    const optCost = solveHeldKarp(n);

    if (!verifyTour(n, optCost)) {
      unreachable();
    }

    if (n == 10) {
      const bfOpt = bruteForceExactTsp(n);
      if (bfOpt != optCost) {
        unreachable();
      }
    }

    h = fnv1a64u64(h, <u64>n);
    h = fnv1a64u64(h, <u64>optCost);
    h = fnv1a64u64(h, lastTransitions);
    for (let i: i32 = 0; i < n; i++) {
      h = fnv1a64u64(h, <u64>load<i32>(TOUR_PTR + (<usize>i << 2)));
    }
  }

  return h;
}
