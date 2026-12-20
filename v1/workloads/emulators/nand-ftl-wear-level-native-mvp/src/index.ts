import "./abort";
import {
  NUM_BLOCKS,
  NUM_LBAS,
  getBlockErase,
  getPayloadWord,
  statBlockErases,
  statGcMigrated,
  statGcRuns,
  statHostWrites,
  statNandPrograms,
  statNandReads,
  statWearLevelRuns,
  statWearMovedPages,
} from "./flash";
import { ftlRead, ftlReset, ftlTrim, ftlWrite, getL2p } from "./ftl";

const SHADOW_W0_PTR: usize = memory.data(NUM_LBAS * 4);
const SHADOW_TAG_PTR: usize = memory.data(NUM_LBAS);

@inline
function fnv64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

function shadowWrite(lba: i32, w0: u32, w1: u32, w2: u32, w3: u32): bool {
  if (!ftlWrite(lba, w0, w1, w2, w3)) return false;
  store<u32>(SHADOW_W0_PTR + (<usize>lba << 2), w0);
  store<u8>(SHADOW_TAG_PTR + lba, 1);
  return true;
}

function shadowTrim(lba: i32): void {
  ftlTrim(lba);
  store<u8>(SHADOW_TAG_PTR + lba, 0);
}

function verifyKat(): u64 {
  ftlReset();
  // Write 128 pages across LBAs 0..127, overwrite LBAs 0..63, verify readback
  for (let i: i32 = 0; i < 128; i++) {
    if (!ftlWrite(i, <u32>(i * 17 + 1), <u32>(i ^ 0xA5A5), 0x12345678, <u32>i)) {
      return 0xDEAD0001;
    }
  }
  for (let i: i32 = 0; i < 64; i++) {
    if (!ftlWrite(i, <u32>(i * 31 + 99), 0x55AA55AA, 0xCAFEBABE, <u32>(i + 100))) {
      return 0xDEAD0002;
    }
  }
  for (let i: i32 = 0; i < 64; i++) {
    const ppn = ftlRead(i);
    if (ppn < 0 || getPayloadWord(ppn, 0) != <u32>(i * 31 + 99)) {
      return 0xDEAD0003;
    }
  }
  ftlTrim(10);
  if (getL2p(10) != -1) return 0xDEAD0004;
  return 0;
}

export function benchmark(): u64 {
  const err = verifyKat();
  if (err != 0) return err;

  ftlReset();
  memory.fill(SHADOW_W0_PTR, 0, NUM_LBAS * 4);
  memory.fill(SHADOW_TAG_PTR, 0, NUM_LBAS);

  let rng: u32 = 0x2468ACE1;
  let seq: u32 = 1;

  // Phase 1: Sequential write of Cold zone (0..2047) and Warm zone (2048..4095)
  for (let lba: i32 = 0; lba < 4096; lba++) {
    const w0 = seq * 0x01010101 ^ <u32>lba;
    if (!shadowWrite(lba, w0, seq, <u32>lba * 2654435761, w0 ^ 0x55555555)) {
      return 0xDEAD0010;
    }
    seq++;
  }

  // Phase 2: Zipfian hot-spot overwrites on LBAs 2048..2559 (18,000 writes -> greedy GC + static wear leveling!)
  for (let step: i32 = 0; step < 18000; step++) {
    rng ^= rng << 13;
    rng ^= rng >> 17;
    rng ^= rng << 5;

    let lba: i32;
    if ((rng & 3) != 0) {
      lba = 2048 + <i32>(rng % 128); // Very hot 128-LBA working set
    } else if ((rng & 15) == 0) {
      lba = 2560 + <i32>(rng % 1536); // Warm random updates
    } else {
      lba = 2048 + <i32>(rng % 512);
    }

    const w0 = rng ^ (seq * 1664525);
    if (!shadowWrite(lba, w0, seq, rng, ~w0)) {
      return 0xDEAD0011;
    }
    seq++;

    if ((step & 63) == 63) {
      const trimLba = 3000 + <i32>((rng >> 8) % 512);
      shadowTrim(trimLba);
    }
  }

  // Phase 3: Full LBA integrity check against shadow oracle
  let h: u64 = 14695981039346656037;
  for (let lba: i32 = 0; lba < 4096; lba++) {
    const expectedValid = load<u8>(SHADOW_TAG_PTR + lba);
    if (expectedValid == 0) {
      if (getL2p(lba) != -1) return 0xDEAD0020;
    } else {
      const ppn = ftlRead(lba);
      if (ppn < 0) return 0xDEAD0021;
      const gotW0 = getPayloadWord(ppn, 0);
      const expW0 = load<u32>(SHADOW_W0_PTR + (<usize>lba << 2));
      if (gotW0 != expW0) return 0xDEAD0022;
      h = fnv64(h, <u64>gotW0);
    }
  }

  // Ensure both greedy GC and static wear leveling actually triggered
  if (statGcRuns == 0 || statBlockErases == 0 || statWearLevelRuns == 0) {
    return 0xDEAD0030;
  }

  // Collect wear distribution across all 128 blocks
  let minErase: u32 = 0xFFFFFFFF;
  let maxErase: u32 = 0;
  for (let b: i32 = 0; b < NUM_BLOCKS; b++) {
    const e = getBlockErase(b);
    if (e < minErase) minErase = e;
    if (e > maxErase) maxErase = e;
    h = fnv64(h, <u64>e);
  }

  h = fnv64(h, statHostWrites);
  h = fnv64(h, statNandPrograms);
  h = fnv64(h, statNandReads);
  h = fnv64(h, statBlockErases);
  h = fnv64(h, statGcRuns);
  h = fnv64(h, statGcMigrated);
  h = fnv64(h, statWearLevelRuns);
  h = fnv64(h, statWearMovedPages);
  h = fnv64(h, <u64>minErase);
  h = fnv64(h, <u64>maxErase);
  return h;
}
