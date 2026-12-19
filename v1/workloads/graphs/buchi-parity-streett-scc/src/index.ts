import {
  fnv1aMix, initGraph, addEdge, addToBadSet, addToGoodSet, buildCsr, generateOmegaAutomaton
} from "./graph";
import {
  FAIR_STATE_PTR, REACH_FAIR_PTR,
  acceptingSccCount, fairCoreStates, fairReachStates, pruningSteps, initAccepts,
  solveStreett, solveRabin
} from "./streett";

function verifyKnownAnswers(): bool {
  // 1. 3-cycle 0->1->2->0 with B0={1}, G0=empty -> rejected
  initGraph(3, 1);
  addEdge(0, 1);
  addEdge(1, 2);
  addEdge(2, 0);
  addToBadSet(1, 0);
  buildCsr();
  solveStreett();
  if (acceptingSccCount != 0 || fairReachStates != 0 || initAccepts) return false;

  // Add G0={2} -> accepted!
  addToGoodSet(2, 0);
  solveStreett();
  if (acceptingSccCount != 1 || fairCoreStates != 3 || !initAccepts) return false;

  // 2. Nested figure-8: 0->1->0 and 1->2->1 with B0={2}, G0=empty
  // Outer SCC {0,1,2} violates B0={2}, prunes {2}, re-decomposes {0,1} -> fair SCC {0,1}!
  initGraph(3, 1);
  addEdge(0, 1);
  addEdge(1, 0);
  addEdge(1, 2);
  addEdge(2, 1);
  addToBadSet(2, 0);
  buildCsr();
  solveStreett();
  if (acceptingSccCount != 1 || fairCoreStates != 2 || fairReachStates != 3 || pruningSteps != 1) {
    return false;
  }

  // 3. Rabin check on same figure-8 with L0={1}, U0={2}
  initGraph(3, 1);
  addEdge(0, 1);
  addEdge(1, 0);
  addEdge(1, 2);
  addEdge(2, 1);
  addToBadSet(1, 0);  // L0 = {1}
  addToGoodSet(2, 0); // U0 = {2}
  buildCsr();
  const rab = solveRabin();
  if (rab != 1 * 1024 + 3) return false;

  return true;
}

export function benchmark(): u64 {
  if (!verifyKnownAnswers()) {
    return 0xDEAD0001;
  }

  let checksum: u64 = 14695981039346656037;

  const sizes: usize = memory.data<i32>([64, 128, 192, 256, 320, 384, 448, 512]);
  const degs: usize = memory.data<i32>([3, 3, 4, 3, 4, 3, 4, 3]);
  const pairCounts: usize = memory.data<i32>([3, 4, 5, 6, 7, 8, 10, 12]);

  for (let tc: i32 = 0; tc < 8; tc++) {
    const n = load<i32>(sizes + <usize>(tc << 2));
    const deg = load<i32>(degs + <usize>(tc << 2));
    const pairs = load<i32>(pairCounts + <usize>(tc << 2));
    const seed: u64 = 0xCAFEBABE12345678 ^ (<u64>tc * 0x9E3779B97F4A7C15);

    generateOmegaAutomaton(n, deg, pairs, seed);

    solveStreett();
    checksum = fnv1aMix(checksum, <u64>acceptingSccCount);
    checksum = fnv1aMix(checksum, <u64>fairCoreStates);
    checksum = fnv1aMix(checksum, <u64>fairReachStates);
    checksum = fnv1aMix(checksum, <u64>pruningSteps);
    checksum = fnv1aMix(checksum, initAccepts ? 1 : 0);

    // Hash fair state bitmask
    let word: u64 = 0;
    for (let v: i32 = 0; v < n; v++) {
      const bit = v & 63;
      if (load<u8>(FAIR_STATE_PTR + <usize>v) != 0) {
        word |= (<u64>1 << bit);
      }
      if (load<u8>(REACH_FAIR_PTR + <usize>v) != 0) {
        word ^= (<u64>1 << ((bit + 17) & 63));
      }
      if (bit == 63 || v == n - 1) {
        checksum = fnv1aMix(checksum, word);
        word = 0;
      }
    }

    const rabinSummary = solveRabin();
    checksum = fnv1aMix(checksum, <u64>rabinSummary);
  }

  return checksum;
}
