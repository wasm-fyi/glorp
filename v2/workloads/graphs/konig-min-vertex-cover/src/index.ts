import "./abort";
import {
  CORE_SCC,
  DM_U,
  DM_V,
  lastCorePairs,
  lastCoverSize,
  lastMaxSccSize,
  lastMisSize,
  lastOverU,
  lastOverV,
  lastSccCount,
  lastUnderU,
  lastUnderV,
  MVC_U,
  MVC_V,
  runKonigAndDulmage,
} from "./dulmage";
import { genDmStructured, genGridBipartite, genRandomBipartite, gNE, gNU, gNV } from "./graph";
import { PAIR_U, solveHopcroftKarp } from "./matching";

@inline
function fnvMix(h: u64, val: u64): u64 {
  let x = h ^ val;
  x *= 1099511628211;
  return x;
}

function hashCase(h: u64, matching: i32): u64 {
  let acc = h;
  acc = fnvMix(acc, <u64>gNU);
  acc = fnvMix(acc, <u64>gNV);
  acc = fnvMix(acc, <u64>gNE);
  acc = fnvMix(acc, <u64>matching);
  acc = fnvMix(acc, <u64>lastCoverSize);
  acc = fnvMix(acc, <u64>lastMisSize);
  acc = fnvMix(acc, <u64>lastUnderU);
  acc = fnvMix(acc, <u64>lastUnderV);
  acc = fnvMix(acc, <u64>lastOverU);
  acc = fnvMix(acc, <u64>lastOverV);
  acc = fnvMix(acc, <u64>lastCorePairs);
  acc = fnvMix(acc, <u64>lastSccCount);
  acc = fnvMix(acc, <u64>lastMaxSccSize);

  for (let u: i32 = 0; u < gNU; u++) {
    const packed =
      (<u64>(load<i32>(PAIR_U + (<usize>u << 2)) + 1) << 16) |
      (<u64>load<i32>(MVC_U + (<usize>u << 2)) << 4) |
      <u64>load<i32>(DM_U + (<usize>u << 2));
    acc = fnvMix(acc, packed);
  }
  for (let v: i32 = 0; v < gNV; v++) {
    const packed =
      (<u64>load<i32>(MVC_V + (<usize>v << 2)) << 4) |
      <u64>load<i32>(DM_V + (<usize>v << 2));
    acc = fnvMix(acc, packed);
  }
  for (let c: i32 = 0; c < lastCorePairs; c++) {
    acc = fnvMix(acc, <u64>(load<i32>(CORE_SCC + (<usize>c << 2)) + 1));
  }
  return acc;
}

export function benchmark(): u64 {
  let checksum: u64 = 14695981039346656037;

  // Case 1: Structured 3-zone Dulmage-Mendelsohn graph with 6 core SCC blocks
  genDmStructured(720, 720, 0xD01A_0001);
  const m1 = solveHopcroftKarp();
  if (m1 < 0 || !runKonigAndDulmage(m1)) return 0xDEAD0001;
  checksum = hashCase(checksum, m1);

  // Case 2: Sparse random bipartite (600 x 600, avg degree 4)
  genRandomBipartite(600, 600, 4, 0xD01A_0002);
  const m2 = solveHopcroftKarp();
  if (m2 < 0 || !runKonigAndDulmage(m2)) return 0xDEAD0002;
  checksum = hashCase(checksum, m2);

  // Case 3: Rectangular over-constrained random bipartite (400 x 700, avg degree 5)
  genRandomBipartite(400, 700, 5, 0xD01A_0003);
  const m3 = solveHopcroftKarp();
  if (m3 < 0 || !runKonigAndDulmage(m3)) return 0xDEAD0003;
  checksum = hashCase(checksum, m3);

  // Case 4: Diluted 32x32 2D grid bipartite graph (1024 vertices)
  genGridBipartite(32, 32, 3, 0xD01A_0004);
  const m4 = solveHopcroftKarp();
  if (m4 < 0 || !runKonigAndDulmage(m4)) return 0xDEAD0004;
  checksum = hashCase(checksum, m4);

  // Case 5: Larger DM structured graph (900 x 840)
  genDmStructured(900, 840, 0xD01A_0005);
  const m5 = solveHopcroftKarp();
  if (m5 < 0 || !runKonigAndDulmage(m5)) return 0xDEAD0005;
  checksum = hashCase(checksum, m5);

  return checksum;
}
