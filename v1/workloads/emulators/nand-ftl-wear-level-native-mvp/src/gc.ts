import {
  BLK_CLOSED,
  NUM_BLOCKS,
  PAGES_PER_BLOCK,
  freeBlockCount,
  getBlockBitmap,
  getBlockErase,
  getBlockState,
  getBlockValid,
  getOobLba,
  getPayloadWord,
  incGcMigrated,
  incGcRuns,
  incWearLevelRuns,
  incWearMovedPages,
  nandEraseBlock,
  nandInvalidatePage,
  nandProgramPage,
} from "./flash";
import { allocGcPage, getL2p, setL2p } from "./ftl";

const STATIC_WL_THRESHOLD: u32 = 3;

function migrateVictimBlock(victim: i32, isWearLevel: bool): bool {
  let bm = getBlockBitmap(victim);
  while (bm != 0) {
    const pg = <i32>ctz(bm);
    bm &= bm - 1;
    const oldPpn = (victim << 6) | pg;
    const lba = getOobLba(oldPpn);
    if (lba >= 0 && getL2p(lba) == oldPpn) {
      const w0 = getPayloadWord(oldPpn, 0);
      const w1 = getPayloadWord(oldPpn, 1);
      const w2 = getPayloadWord(oldPpn, 2);
      const w3 = getPayloadWord(oldPpn, 3);

      const dstPpn = allocGcPage();
      if (dstPpn < 0) return false;
      nandProgramPage(dstPpn, lba, w0, w1, w2, w3);
      setL2p(lba, dstPpn);
      nandInvalidatePage(oldPpn);

      if (isWearLevel) incWearMovedPages();
      else incGcMigrated();
    }
  }
  nandEraseBlock(victim);
  return true;
}

// Greedy garbage collection: pick closed block with fewest valid pages (most garbage)
export function runGreedyGc(): bool {
  let bestVictim: i32 = -1;
  let minValid: i32 = PAGES_PER_BLOCK + 1;
  let minErase: u32 = 0xFFFFFFFF;

  for (let b: i32 = 0; b < NUM_BLOCKS; b++) {
    if (getBlockState(b) != BLK_CLOSED) continue;
    const v = getBlockValid(b);
    const e = getBlockErase(b);
    if (v < minValid || (v == minValid && e < minErase)) {
      minValid = v;
      minErase = e;
      bestVictim = b;
    }
  }

  if (bestVictim < 0) return false;
  incGcRuns();
  return migrateVictimBlock(bestVictim, false);
}

// Static wear leveling: if erase-count spread exceeds STATIC_WL_THRESHOLD, migrate the
// coldest (least-erased) closed block so cold static data moves off low-wear blocks.
export function checkAndRunStaticWearLevel(): void {
  if (freeBlockCount < 2) return;

  let maxErase: u32 = 0;
  let minClosedErase: u32 = 0xFFFFFFFF;
  let coldVictim: i32 = -1;

  for (let b: i32 = 0; b < NUM_BLOCKS; b++) {
    const e = getBlockErase(b);
    if (e > maxErase) maxErase = e;
    if (getBlockState(b) == BLK_CLOSED) {
      if (e < minClosedErase) {
        minClosedErase = e;
        coldVictim = b;
      }
    }
  }

  if (coldVictim >= 0 && maxErase > minClosedErase && (maxErase - minClosedErase) >= STATIC_WL_THRESHOLD) {
    incWearLevelRuns();
    migrateVictimBlock(coldVictim, true);
  }
}
