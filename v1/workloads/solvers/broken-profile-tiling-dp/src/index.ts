// Bitmask Broken-Profile Grid Tiling DP Suite
// Counts exact domino, L-tromino, and Hamiltonian cycle tilings on rectangular and obstructed grids.
// Pure Wasm 1.0 MVP, zero imports, 100% deterministic & idempotent.

import { arenaAllocU8, arenaMark, arenaRewind, arenaReset } from "./arena";
import { countDominoTilings } from "./domino";
import { countHamiltonianCycles } from "./hamiltonian";
import { countTrominoTilings } from "./tromino";

@inline
function mix64(h: u64, v: u64): u64 {
  let x = h ^ (v + 0x9e3779b97f4a7c15);
  x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9;
  x = (x ^ (x >> 27)) * 0x94d049bb133111eb;
  return x ^ (x >> 31);
}

function makeEmptyGrid(rows: i32, cols: i32): usize {
  const ptr = arenaAllocU8(rows * cols);
  for (let i = 0; i < rows * cols; i++) {
    store<u8>(ptr + <usize>i, 0);
  }
  return ptr;
}

function makeObstructedGrid(rows: i32, cols: i32, seed: u64, densityPct: i32): usize {
  const ptr = arenaAllocU8(rows * cols);
  let s = seed;
  let freeCells: i32 = 0;
  for (let c = 0; c < cols; c++) {
    for (let r = 0; r < rows; r++) {
      s = s * 6364136223846793005 + 1442695040888963407;
      const pct = <i32>((s >> 33) % 100);
      const blk: u8 = pct < densityPct ? 1 : 0;
      store<u8>(ptr + <usize>(c * rows + r), blk);
      if (blk == 0) freeCells++;
    }
  }
  // Ensure free cell count is even for dominoes / multiple of 3 where needed by clearing corner
  if ((freeCells & 1) != 0) {
    store<u8>(ptr, load<u8>(ptr) ^ 1);
  }
  return ptr;
}

export function benchmark(): u64 {
  arenaReset();
  let acc: u64 = 0x517cc1b727220a95;

  // 1. Exact Domino Tilings (with analytical invariants)
  {
    const m = arenaMark();
    const g4x4 = makeEmptyGrid(4, 4);
    const d4x4 = countDominoTilings(4, 4, g4x4);
    if (d4x4 != 36) unreachable();
    acc = mix64(acc, d4x4);

    const g6x6 = makeEmptyGrid(6, 6);
    const d6x6 = countDominoTilings(6, 6, g6x6);
    if (d6x6 != 6728) unreachable();
    acc = mix64(acc, d6x6);

    const g8x8 = makeEmptyGrid(8, 8);
    const d8x8 = countDominoTilings(8, 8, g8x8);
    if (d8x8 != 12988816) unreachable();
    acc = mix64(acc, d8x8);

    const g8x12 = makeEmptyGrid(8, 12);
    acc = mix64(acc, countDominoTilings(8, 12, g8x12));

    const g10x10 = makeEmptyGrid(10, 10);
    acc = mix64(acc, countDominoTilings(10, 10, g10x10));

    // Obstructed 8x14 grids
    for (let k = 0; k < 4; k++) {
      const obs = makeObstructedGrid(8, 14, 0x1000 + <u64>k * 7919, 12 + k * 4);
      acc = mix64(acc, countDominoTilings(8, 14, obs));
    }
    arenaRewind(m);
  }

  // 2. Exact L-Tromino Tilings
  {
    const m = arenaMark();
    const g2x3 = makeEmptyGrid(2, 3);
    const t2x3 = countTrominoTilings(2, 3, g2x3);
    if (t2x3 != 2) unreachable();
    acc = mix64(acc, t2x3);

    const g3x4 = makeEmptyGrid(3, 4);
    acc = mix64(acc, countTrominoTilings(3, 4, g3x4));

    const g4x6 = makeEmptyGrid(4, 6);
    acc = mix64(acc, countTrominoTilings(4, 6, g4x6));

    const g5x6 = makeEmptyGrid(5, 6);
    acc = mix64(acc, countTrominoTilings(5, 6, g5x6));

    const g6x6 = makeEmptyGrid(6, 6);
    acc = mix64(acc, countTrominoTilings(6, 6, g6x6));

    const g6x8 = makeEmptyGrid(6, 8);
    acc = mix64(acc, countTrominoTilings(6, 8, g6x8));

    // Obstructed 6x9 grid with 3-divisible free cells
    const obsT = makeEmptyGrid(6, 9);
    store<u8>(obsT + 7, 1);
    store<u8>(obsT + 20, 1);
    store<u8>(obsT + 38, 1);
    acc = mix64(acc, countTrominoTilings(6, 9, obsT));
    arenaRewind(m);
  }

  // 3. Exact Hamiltonian Cycle Counting (Plug-DP)
  {
    const m = arenaMark();
    const g4x4 = makeEmptyGrid(4, 4);
    const h4x4 = countHamiltonianCycles(4, 4, g4x4);
    if (h4x4 != 6) unreachable();
    acc = mix64(acc, h4x4);

    const g4x6 = makeEmptyGrid(4, 6);
    const h4x6 = countHamiltonianCycles(4, 6, g4x6);
    if (h4x6 != 37) unreachable();
    acc = mix64(acc, h4x6);

    const g6x6 = makeEmptyGrid(6, 6);
    const h6x6 = countHamiltonianCycles(6, 6, g6x6);
    if (h6x6 != 1072) unreachable();
    acc = mix64(acc, h6x6);

    const g6x8 = makeEmptyGrid(6, 8);
    acc = mix64(acc, countHamiltonianCycles(6, 8, g6x8));

    const g7x8 = makeEmptyGrid(7, 8);
    acc = mix64(acc, countHamiltonianCycles(7, 8, g7x8));

    // Obstructed 6x7 grid with 2 non-adjacent obstacles (even free count = 40)
    const obsH = makeEmptyGrid(6, 7);
    store<u8>(obsH + <usize>(2 * 6 + 2), 1);
    store<u8>(obsH + <usize>(4 * 6 + 3), 1);
    acc = mix64(acc, countHamiltonianCycles(6, 7, obsH));
    arenaRewind(m);
  }

  return acc;
}
