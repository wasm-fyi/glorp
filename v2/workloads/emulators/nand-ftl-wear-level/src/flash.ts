// Physical NAND Flash Array: 128 erase blocks x 64 pages/block (8,192 physical pages)
export const NUM_BLOCKS: i32 = 128;
export const PAGES_PER_BLOCK: i32 = 64;
export const TOTAL_PAGES: i32 = NUM_BLOCKS * PAGES_PER_BLOCK; // 8,192
export const NUM_LBAS: i32 = 6144; // ~25% over-provisioning (32 spare blocks)

export const PAGE_FREE: u8 = 0;
export const PAGE_VALID: u8 = 1;
export const PAGE_INVALID: u8 = 2;

export const BLK_FREE: u8 = 0;
export const BLK_OPEN_HOST: u8 = 1;
export const BLK_OPEN_GC: u8 = 2;
export const BLK_CLOSED: u8 = 3;

// Static zero-import backing buffers
const PAYLOAD_PTR: usize = memory.data(TOTAL_PAGES * 16); // 16B simulated page payload (4 x u32)
const OOB_LBA_PTR: usize = memory.data(TOTAL_PAGES * 4);  // i32 logical LBA
const OOB_SEQ_PTR: usize = memory.data(TOTAL_PAGES * 4);  // u32 write sequence
const OOB_CRC_PTR: usize = memory.data(TOTAL_PAGES * 4);  // u32 payload ECC/CRC tag
const PAGE_STATE_PTR: usize = memory.data(TOTAL_PAGES);   // u8 page state

const BLK_BITMAP_PTR: usize = memory.data(NUM_BLOCKS * 8); // u64 valid-page bitmap (64 pages)
const BLK_VALID_PTR: usize = memory.data(NUM_BLOCKS * 2);  // u16 valid count
const BLK_INVAL_PTR: usize = memory.data(NUM_BLOCKS * 2);  // u16 invalid count
const BLK_ERASE_PTR: usize = memory.data(NUM_BLOCKS * 4);  // u32 erase count
const BLK_STATE_PTR: usize = memory.data(NUM_BLOCKS);      // u8 block state
const BLK_CURSOR_PTR: usize = memory.data(NUM_BLOCKS);     // u8 next page offset

export let statHostWrites: u64 = 0;
export let statNandPrograms: u64 = 0;
export let statNandReads: u64 = 0;
export let statBlockErases: u64 = 0;
export let statGcRuns: u64 = 0;
export let statGcMigrated: u64 = 0;
export let statWearLevelRuns: u64 = 0;
export let statWearMovedPages: u64 = 0;
export let freeBlockCount: i32 = NUM_BLOCKS;
export let writeSeqCounter: u32 = 1;

@inline
export function computePageCrc(lba: i32, w0: u32, w1: u32, w2: u32, w3: u32): u32 {
  let c: u32 = <u32>lba ^ 0x9E3779B9;
  c = rotl(c ^ w0, 5) * 0x85EBCA6B;
  c = rotl(c ^ w1, 7) * 0xC2B2AE35;
  c = rotl(c ^ w2, 11) * 0x27D4EB2F;
  c = rotl(c ^ w3, 13) ^ (c >> 16);
  return c;
}

export function flashReset(): void {
  memory.fill(PAYLOAD_PTR, 0xFF, TOTAL_PAGES * 16);
  memory.fill(OOB_LBA_PTR, 0xFF, TOTAL_PAGES * 4);
  memory.fill(OOB_SEQ_PTR, 0, TOTAL_PAGES * 4);
  memory.fill(OOB_CRC_PTR, 0, TOTAL_PAGES * 4);
  memory.fill(PAGE_STATE_PTR, PAGE_FREE, TOTAL_PAGES);

  memory.fill(BLK_BITMAP_PTR, 0, NUM_BLOCKS * 8);
  memory.fill(BLK_VALID_PTR, 0, NUM_BLOCKS * 2);
  memory.fill(BLK_INVAL_PTR, 0, NUM_BLOCKS * 2);
  memory.fill(BLK_ERASE_PTR, 0, NUM_BLOCKS * 4);
  memory.fill(BLK_STATE_PTR, BLK_FREE, NUM_BLOCKS);
  memory.fill(BLK_CURSOR_PTR, 0, NUM_BLOCKS);

  statHostWrites = 0;
  statNandPrograms = 0;
  statNandReads = 0;
  statBlockErases = 0;
  statGcRuns = 0;
  statGcMigrated = 0;
  statWearLevelRuns = 0;
  statWearMovedPages = 0;
  freeBlockCount = NUM_BLOCKS;
  writeSeqCounter = 1;
}

@inline export function getPageState(ppn: i32): u8 { return load<u8>(PAGE_STATE_PTR + ppn); }
@inline export function setPageState(ppn: i32, st: u8): void { store<u8>(PAGE_STATE_PTR + ppn, st); }
@inline export function getOobLba(ppn: i32): i32 { return load<i32>(OOB_LBA_PTR + (<usize>ppn << 2)); }
@inline export function getOobSeq(ppn: i32): u32 { return load<u32>(OOB_SEQ_PTR + (<usize>ppn << 2)); }
@inline export function getOobCrc(ppn: i32): u32 { return load<u32>(OOB_CRC_PTR + (<usize>ppn << 2)); }

@inline export function getPayloadWord(ppn: i32, lane: i32): u32 {
  return load<u32>(PAYLOAD_PTR + (<usize>ppn << 4) + (<usize>lane << 2));
}

@inline export function getBlockBitmap(blk: i32): u64 { return load<u64>(BLK_BITMAP_PTR + (<usize>blk << 3)); }
@inline export function setBlockBitmap(blk: i32, bm: u64): void { store<u64>(BLK_BITMAP_PTR + (<usize>blk << 3), bm); }
@inline export function getBlockValid(blk: i32): i32 { return <i32>load<u16>(BLK_VALID_PTR + (<usize>blk << 1)); }
@inline export function setBlockValid(blk: i32, v: i32): void { store<u16>(BLK_VALID_PTR + (<usize>blk << 1), <u16>v); }
@inline export function getBlockInvalid(blk: i32): i32 { return <i32>load<u16>(BLK_INVAL_PTR + (<usize>blk << 1)); }
@inline export function setBlockInvalid(blk: i32, v: i32): void { store<u16>(BLK_INVAL_PTR + (<usize>blk << 1), <u16>v); }
@inline export function getBlockErase(blk: i32): u32 { return load<u32>(BLK_ERASE_PTR + (<usize>blk << 2)); }
@inline export function setBlockErase(blk: i32, v: u32): void { store<u32>(BLK_ERASE_PTR + (<usize>blk << 2), v); }
@inline export function getBlockState(blk: i32): u8 { return load<u8>(BLK_STATE_PTR + blk); }
@inline export function setBlockState(blk: i32, st: u8): void { store<u8>(BLK_STATE_PTR + blk, st); }
@inline export function getBlockCursor(blk: i32): i32 { return <i32>load<u8>(BLK_CURSOR_PTR + blk); }
@inline export function setBlockCursor(blk: i32, c: i32): void { store<u8>(BLK_CURSOR_PTR + blk, <u8>c); }

export function incHostWrites(): void { statHostWrites++; }
export function incGcRuns(): void { statGcRuns++; }
export function incGcMigrated(): void { statGcMigrated++; }
export function incWearLevelRuns(): void { statWearLevelRuns++; }
export function incWearMovedPages(): void { statWearMovedPages++; }
export function decFreeBlocks(): void { freeBlockCount--; }

export function nandProgramPage(ppn: i32, lba: i32, w0: u32, w1: u32, w2: u32, w3: u32): void {
  const blk = ppn >> 6;
  const pg = ppn & 63;
  const pOff = PAYLOAD_PTR + (<usize>ppn << 4);
  store<u32>(pOff + 0, w0);
  store<u32>(pOff + 4, w1);
  store<u32>(pOff + 8, w2);
  store<u32>(pOff + 12, w3);

  store<i32>(OOB_LBA_PTR + (<usize>ppn << 2), lba);
  store<u32>(OOB_SEQ_PTR + (<usize>ppn << 2), writeSeqCounter++);
  store<u32>(OOB_CRC_PTR + (<usize>ppn << 2), computePageCrc(lba, w0, w1, w2, w3));
  setPageState(ppn, PAGE_VALID);

  const bm = getBlockBitmap(blk) | (1 << <u64>pg);
  setBlockBitmap(blk, bm);
  setBlockValid(blk, getBlockValid(blk) + 1);
  statNandPrograms++;
}

export function nandReadAndVerify(ppn: i32, expectedLba: i32): bool {
  statNandReads++;
  if (getPageState(ppn) != PAGE_VALID) return false;
  if (getOobLba(ppn) != expectedLba) return false;
  const pOff = PAYLOAD_PTR + (<usize>ppn << 4);
  const w0 = load<u32>(pOff + 0);
  const w1 = load<u32>(pOff + 4);
  const w2 = load<u32>(pOff + 8);
  const w3 = load<u32>(pOff + 12);
  return computePageCrc(expectedLba, w0, w1, w2, w3) == getOobCrc(ppn);
}

export function nandInvalidatePage(ppn: i32): void {
  if (getPageState(ppn) != PAGE_VALID) return;
  const blk = ppn >> 6;
  const pg = ppn & 63;
  setPageState(ppn, PAGE_INVALID);
  setBlockBitmap(blk, getBlockBitmap(blk) & ~(1 << <u64>pg));
  setBlockValid(blk, getBlockValid(blk) - 1);
  setBlockInvalid(blk, getBlockInvalid(blk) + 1);
}

export function nandEraseBlock(blk: i32): void {
  const basePpn = blk << 6;
  memory.fill(PAYLOAD_PTR + (<usize>basePpn << 4), 0xFF, PAGES_PER_BLOCK * 16);
  memory.fill(OOB_LBA_PTR + (<usize>basePpn << 2), 0xFF, PAGES_PER_BLOCK * 4);
  memory.fill(PAGE_STATE_PTR + basePpn, PAGE_FREE, PAGES_PER_BLOCK);

  setBlockBitmap(blk, 0);
  setBlockValid(blk, 0);
  setBlockInvalid(blk, 0);
  setBlockCursor(blk, 0);
  setBlockState(blk, BLK_FREE);
  setBlockErase(blk, getBlockErase(blk) + 1);
  freeBlockCount++;
  statBlockErases++;
}
