import {
  BLK_CLOSED,
  BLK_FREE,
  BLK_OPEN_GC,
  BLK_OPEN_HOST,
  NUM_BLOCKS,
  NUM_LBAS,
  PAGES_PER_BLOCK,
  decFreeBlocks,
  flashReset,
  freeBlockCount,
  getBlockCursor,
  getBlockErase,
  getBlockState,
  incHostWrites,
  nandInvalidatePage,
  nandProgramPage,
  nandReadAndVerify,
  setBlockCursor,
  setBlockState,
} from "./flash";
import { checkAndRunStaticWearLevel, runGreedyGc } from "./gc";

const L2P_PTR: usize = memory.data(NUM_LBAS * 4);
const GC_LOW_WATERMARK: i32 = 4;

export let hostOpenBlock: i32 = -1;
export let gcOpenBlock: i32 = -1;

@inline
export function getL2p(lba: i32): i32 {
  return load<i32>(L2P_PTR + (<usize>lba << 2));
}

@inline
export function setL2p(lba: i32, ppn: i32): void {
  store<i32>(L2P_PTR + (<usize>lba << 2), ppn);
}

// Dynamic wear leveling: allocate the free block with the lowest erase count
export function acquireFreeBlock(newState: u8): i32 {
  let bestBlk: i32 = -1;
  let bestErase: u32 = 0xFFFFFFFF;
  for (let b: i32 = 0; b < NUM_BLOCKS; b++) {
    if (getBlockState(b) == BLK_FREE) {
      const e = getBlockErase(b);
      if (e < bestErase) {
        bestErase = e;
        bestBlk = b;
      }
    }
  }
  if (bestBlk < 0) return -1;
  setBlockState(bestBlk, newState);
  setBlockCursor(bestBlk, 0);
  decFreeBlocks();
  return bestBlk;
}

export function ftlReset(): void {
  flashReset();
  memory.fill(L2P_PTR, 0xFF, NUM_LBAS * 4); // -1 = unmapped
  hostOpenBlock = acquireFreeBlock(BLK_OPEN_HOST);
  gcOpenBlock = acquireFreeBlock(BLK_OPEN_GC);
}

export function allocGcPage(): i32 {
  if (gcOpenBlock < 0 || getBlockCursor(gcOpenBlock) >= PAGES_PER_BLOCK) {
    if (gcOpenBlock >= 0) {
      setBlockState(gcOpenBlock, BLK_CLOSED);
    }
    gcOpenBlock = acquireFreeBlock(BLK_OPEN_GC);
    if (gcOpenBlock < 0) return -1;
  }
  const pg = getBlockCursor(gcOpenBlock);
  setBlockCursor(gcOpenBlock, pg + 1);
  return (gcOpenBlock << 6) | pg;
}

function allocHostPage(): i32 {
  while (freeBlockCount <= GC_LOW_WATERMARK) {
    if (!runGreedyGc()) break;
  }
  if (hostOpenBlock < 0 || getBlockCursor(hostOpenBlock) >= PAGES_PER_BLOCK) {
    if (hostOpenBlock >= 0) {
      setBlockState(hostOpenBlock, BLK_CLOSED);
    }
    while (freeBlockCount <= 1) {
      if (!runGreedyGc()) break;
    }
    hostOpenBlock = acquireFreeBlock(BLK_OPEN_HOST);
    if (hostOpenBlock < 0) return -1;
  }
  const pg = getBlockCursor(hostOpenBlock);
  setBlockCursor(hostOpenBlock, pg + 1);
  return (hostOpenBlock << 6) | pg;
}

export function ftlWrite(lba: i32, w0: u32, w1: u32, w2: u32, w3: u32): bool {
  if (lba < 0 || lba >= NUM_LBAS) return false;
  incHostWrites();

  const newPpn = allocHostPage();
  if (newPpn < 0) return false;

  const oldPpn = getL2p(lba);
  if (oldPpn >= 0) {
    nandInvalidatePage(oldPpn);
  }

  nandProgramPage(newPpn, lba, w0, w1, w2, w3);
  setL2p(lba, newPpn);

  if ((newPpn & 63) == 63) {
    checkAndRunStaticWearLevel();
  }
  return true;
}

export function ftlRead(lba: i32): i32 {
  if (lba < 0 || lba >= NUM_LBAS) return -1;
  const ppn = getL2p(lba);
  if (ppn < 0) return -1;
  if (!nandReadAndVerify(ppn, lba)) return -2;
  return ppn;
}

export function ftlTrim(lba: i32): void {
  if (lba < 0 || lba >= NUM_LBAS) return;
  const oldPpn = getL2p(lba);
  if (oldPpn >= 0) {
    nandInvalidatePage(oldPpn);
    setL2p(lba, -1);
  }
}
