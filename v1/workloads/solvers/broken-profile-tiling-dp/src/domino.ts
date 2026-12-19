// Exact Domino (1x2 / 2x1) Tiling Counter via cell-by-cell broken-profile bitmask DP.
// Supports arbitrary obstacle masks on R x C grids (R <= 10).

import { arenaAllocU64, arenaMark, arenaRewind, zeroU64 } from "./arena";

export function countDominoTilings(rows: i32, cols: i32, blockedPtr: usize): u64 {
  const mark = arenaMark();
  const numMasks = 1 << rows;
  let cur = arenaAllocU64(numMasks);
  let nxt = arenaAllocU64(numMasks);
  zeroU64(cur, numMasks);
  store<u64>(cur, 1);

  for (let c = 0; c < cols; c++) {
    for (let r = 0; r < rows; r++) {
      zeroU64(nxt, numMasks);
      const isBlocked = load<u8>(blockedPtr + <usize>(c * rows + r)) != 0;
      const rightBlocked = (c + 1 >= cols) || (load<u8>(blockedPtr + <usize>((c + 1) * rows + r)) != 0);
      const downBlocked = (r + 1 >= rows) || (load<u8>(blockedPtr + <usize>(c * rows + (r + 1))) != 0);
      const bitR: i32 = 1 << r;
      const bitDown: i32 = 1 << (r + 1);

      for (let mask = 0; mask < numMasks; mask++) {
        const ways = load<u64>(cur + ((<usize>mask) << 3));
        if (ways == 0) continue;

        if (isBlocked) {
          // Blocked cell cannot be pre-covered from left
          if ((mask & bitR) == 0) {
            const p = nxt + ((<usize>mask) << 3);
            store<u64>(p, load<u64>(p) + ways);
          }
        } else if ((mask & bitR) != 0) {
          // Already covered from left; advance frontier clearing bit r
          const nm = mask ^ bitR;
          const p = nxt + ((<usize>nm) << 3);
          store<u64>(p, load<u64>(p) + ways);
        } else {
          // Must cover (r, c) now with horizontal or vertical domino
          if (!rightBlocked) {
            const nm = mask | bitR;
            const p = nxt + ((<usize>nm) << 3);
            store<u64>(p, load<u64>(p) + ways);
          }
          if (!downBlocked && (mask & bitDown) == 0) {
            const nm = mask | bitDown;
            const p = nxt + ((<usize>nm) << 3);
            store<u64>(p, load<u64>(p) + ways);
          }
        }
      }

      const tmp = cur;
      cur = nxt;
      nxt = tmp;
    }
  }

  const ans = load<u64>(cur);
  arenaRewind(mark);
  return ans;
}
