import "./abort";
import {
  MemOp,
  addInst,
  beginBlock,
  endBlock,
  finalizeCfgEdges,
  gNumInsts,
  instDead,
  objIsLocal,
  resetCfg,
  setNumObjs,
  simulateCfg,
} from "./cfg";
import { DseStats, runMemorySSADSE } from "./dse";

@inline
function mix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 0x100000001b3;
  h ^= h >>> 33;
  h *= 0xff51afd7ed558ccd;
  h ^= h >>> 33;
  return h;
}

const gStats = new DseStats();

function resetStats(): void {
  gStats.memDefs = 0;
  gStats.memUses = 0;
  gStats.memPhis = 0;
  gStats.eliminatedSameBlock = 0;
  gStats.eliminatedCrossBlock = 0;
  gStats.eliminatedLocalDead = 0;
}

/// 0: Same-block + cross-block diamond partial overwrite (MUST eliminate 3 dead stores)
function buildDiamondDseCase(): void {
  resetCfg();
  setNumObjs(3);
  // obj 0, 1 escaping; obj 2 local stack alloca
  unchecked((objIsLocal[2] = 1));

  const b0 = beginBlock();
  // Dead same-block store to obj0[0..8) overwritten immediately by obj0[0..8)
  addInst(b0, MemOp.Store, 0, 0, 8, -1, 0, 0x1122334455667788, -1, -1);
  // Store to obj1[0..8) overwritten across BOTH arms of diamond!
  addInst(b0, MemOp.Store, 1, 0, 8, -1, 0, 0xAABBCCDDEEFF0011, -1, -1);
  // Store to local stack obj2[0..4) never read
  addInst(b0, MemOp.Store, 2, 0, 4, -1, 0, 0xCAFEBABE, -1, -1);
  // Overwrite obj0[0..8) in same block
  addInst(b0, MemOp.Store, 0, 0, 8, -1, 0, 0x9988776655443322, -1, -1);
  addInst(b0, MemOp.Br, -1, 0, 0, -1, 0, 0, 1, 2);
  endBlock(b0);

  // b1: overwrites full obj1[0..8)
  const b1 = beginBlock();
  addInst(b1, MemOp.Store, 1, 0, 8, -1, 0, 0x123456789ABCDEF0, -1, -1);
  addInst(b1, MemOp.Jump, -1, 0, 0, -1, 0, 0, 3, -1);
  endBlock(b1);

  // b2: overwrites obj1[0..4) and obj1[4..8) in two halves!
  const b2 = beginBlock();
  addInst(b2, MemOp.Store, 1, 0, 4, -1, 0, 0xDEADBEEF, -1, -1);
  addInst(b2, MemOp.Store, 1, 4, 4, -1, 0, 0xFEEDFACE, -1, -1);
  addInst(b2, MemOp.Jump, -1, 0, 0, -1, 0, 0, 3, -1);
  endBlock(b2);

  // b3: read obj1[0..8) and return
  const b3 = beginBlock();
  addInst(b3, MemOp.Load, 1, 0, 8, -1, 0, 0, -1, -1);
  addInst(b3, MemOp.Load, 0, 0, 8, -1, 0, 0, -1, -1);
  addInst(b3, MemOp.Ret, -1, 0, 0, -1, 0, 0, -1, -1);
  endBlock(b3);

  finalizeCfgEdges();
}

/// 1: Aliasing Load + Call escape barrier MUST preserve earlier store!
function buildBarrierCase(): void {
  resetCfg();
  setNumObjs(2);

  const b0 = beginBlock();
  addInst(b0, MemOp.Store, 0, 0, 8, -1, 0, 0x1111222233334444, -1, -1);
  addInst(b0, MemOp.Store, 1, 0, 8, -1, 0, 0x5555666677778888, -1, -1);
  // Load obj0[4..8) overlaps first store -> first store MUST stay LIVE!
  addInst(b0, MemOp.Load, 0, 4, 4, -1, 0, 0, -1, -1);
  // Call reading obj1 (readMask = 2) -> second store MUST stay LIVE!
  addInst(b0, MemOp.Call, -1, 0, 0, -1, 0, 2, -1, -1);
  addInst(b0, MemOp.Store, 0, 0, 8, -1, 0, 0x9999AAAABBBBCCCC, -1, -1);
  addInst(b0, MemOp.Store, 1, 0, 8, -1, 0, 0xDDDDEEEEFFFF0000, -1, -1);
  addInst(b0, MemOp.Ret, -1, 0, 0, -1, 0, 0, -1, -1);
  endBlock(b0);

  finalizeCfgEdges();
}

/// 2: Memcpy clobber + partial byte-range preservation + multi-block post-dom
function buildMemcpyChainCase(variant: i32): void {
  resetCfg();
  setNumObjs(5);
  unchecked((objIsLocal[3] = 1));
  unchecked((objIsLocal[4] = 1));

  const b0 = beginBlock();
  // Dead store to obj0[0..16) clobbered later by memcpy from obj1[0..16)
  addInst(b0, MemOp.Store, 0, 0, 8, -1, 0, 0x0102030405060708 ^ (<u64>variant * 13), -1, -1);
  addInst(b0, MemOp.Store, 0, 8, 8, -1, 0, 0x1112131415161718, -1, -1);
  // Store into obj1[0..8) that IS read by memcpy -> MUST stay live
  addInst(b0, MemOp.Store, 1, 0, 8, -1, 0, 0xA1A2A3A4A5A6A7A8 + <u64>variant, -1, -1);
  // Dead store to local obj3
  addInst(b0, MemOp.Store, 3, 2, 6, -1, 0, 0x33445566, -1, -1);
  // Partially overwritten store to obj2[0..8): only [0..4) overwritten in b1/b2 -> obj2[0..8) MUST stay live!
  addInst(b0, MemOp.Store, 2, 0, 8, -1, 0, 0xB1B2B3B4B5B6B7B8, -1, -1);
  addInst(b0, MemOp.Br, -1, 0, 0, -1, 0, 0, 1, 2);
  endBlock(b0);

  const b1 = beginBlock();
  addInst(b1, MemOp.Memcpy, 0, 0, 16, 1, 0, 0, -1, -1);
  addInst(b1, MemOp.Store, 2, 0, 4, -1, 0, 0x77777777, -1, -1);
  addInst(b1, MemOp.Jump, -1, 0, 0, -1, 0, 0, 3, -1);
  endBlock(b1);

  const b2 = beginBlock();
  addInst(b2, MemOp.Memcpy, 0, 0, 16, 1, 0, 0, -1, -1);
  addInst(b2, MemOp.Store, 2, 0, 4, -1, 0, 0x88888888, -1, -1);
  addInst(b2, MemOp.Jump, -1, 0, 0, -1, 0, 0, 3, -1);
  endBlock(b2);

  const b3 = beginBlock();
  // Dead store to obj4 -> overwritten right below in b3
  addInst(b3, MemOp.Store, 4, 0, 8, -1, 0, 0x11111111, -1, -1);
  addInst(b3, MemOp.Store, 4, 0, 8, -1, 0, 0x22222222, -1, -1);
  addInst(b3, MemOp.Load, 4, 0, 8, -1, 0, 0, -1, -1);
  addInst(b3, MemOp.Load, 0, 0, 16, -1, 0, 0, -1, -1);
  addInst(b3, MemOp.Load, 2, 0, 8, -1, 0, 0, -1, -1);
  addInst(b3, MemOp.Ret, -1, 0, 0, -1, 0, 0, -1, -1);
  endBlock(b3);

  finalizeCfgEdges();
}

/// 3..7: Procedural multi-block aliasing CFG suite
function buildProceduralCfg(seed: u32): void {
  resetCfg();
  setNumObjs(6);
  unchecked((objIsLocal[4] = 1));
  unchecked((objIsLocal[5] = 1));

  let rng: u32 = seed * 0x9E3779B9 ^ 0x13572468;
  const b0 = beginBlock();
  for (let i: i32 = 0; i < 6; i++) {
    rng ^= rng << 13;
    rng ^= rng >>> 17;
    rng ^= rng << 5;
    const obj = <i8>(rng % 6);
    const off = <u8>((rng >>> 4) & 8);
    addInst(b0, MemOp.Store, obj, off, 8, -1, 0, <u64>rng | (<u64>i << 32), -1, -1);
  }
  addInst(b0, MemOp.Br, -1, 0, 0, -1, 0, 0, 1, 2);
  endBlock(b0);

  const b1 = beginBlock();
  addInst(b1, MemOp.Store, 0, 0, 8, -1, 0, 0xAAAA0001 ^ <u64>seed, -1, -1);
  addInst(b1, MemOp.Store, 0, 8, 8, -1, 0, 0xBBBB0002, -1, -1);
  addInst(b1, MemOp.Memcpy, 2, 0, 8, 1, 0, 0, -1, -1);
  addInst(b1, MemOp.Br, -1, 0, 0, -1, 0, 1, 3, 4);
  endBlock(b1);

  const b2 = beginBlock();
  addInst(b2, MemOp.Store, 0, 0, 16, -1, 0, 0xCCCC0003 ^ <u64>seed, -1, -1);
  addInst(b2, MemOp.Load, 1, 0, 8, -1, 0, 0, -1, -1);
  addInst(b2, MemOp.Store, 2, 0, 8, -1, 0, 0xDDDD0004, -1, -1);
  addInst(b2, MemOp.Jump, -1, 0, 0, -1, 0, 0, 4, -1);
  endBlock(b2);

  const b3 = beginBlock();
  addInst(b3, MemOp.Store, 3, 0, 8, -1, 0, 0xEEEE0005, -1, -1);
  addInst(b3, MemOp.Call, -1, 0, 0, -1, 0, 1 << 3, -1, -1);
  addInst(b3, MemOp.Jump, -1, 0, 0, -1, 0, 0, 4, -1);
  endBlock(b3);

  const b4 = beginBlock();
  addInst(b4, MemOp.Store, 0, 0, 16, -1, 0, 0xFFFF0006, -1, -1);
  addInst(b4, MemOp.Load, 0, 0, 16, -1, 0, 0, -1, -1);
  addInst(b4, MemOp.Load, 2, 0, 8, -1, 0, 0, -1, -1);
  addInst(b4, MemOp.Ret, -1, 0, 0, -1, 0, 0, -1, -1);
  endBlock(b4);

  finalizeCfgEdges();
}

function verifySoundness(branchMaskCount: i32): u64 {
  let pre0: u64 = 0;
  let pre1: u64 = 0;
  let pre2: u64 = 0;
  let pre3: u64 = 0;
  if (branchMaskCount >= 1) pre0 = simulateCfg(0);
  if (branchMaskCount >= 2) pre1 = simulateCfg(1);
  if (branchMaskCount >= 3) pre2 = simulateCfg(2);
  if (branchMaskCount >= 4) pre3 = simulateCfg(3);

  resetStats();
  runMemorySSADSE(gStats);

  let h: u64 = 0xcbf29ce484222325;
  if (branchMaskCount >= 1) {
    const post0 = simulateCfg(0);
    if (post0 != pre0) return 0xDEAD1000;
    h = mix64(h, post0);
  }
  if (branchMaskCount >= 2) {
    const post1 = simulateCfg(1);
    if (post1 != pre1) return 0xDEAD1001;
    h = mix64(h, post1);
  }
  if (branchMaskCount >= 3) {
    const post2 = simulateCfg(2);
    if (post2 != pre2) return 0xDEAD1002;
    h = mix64(h, post2);
  }
  if (branchMaskCount >= 4) {
    const post3 = simulateCfg(3);
    if (post3 != pre3) return 0xDEAD1003;
    h = mix64(h, post3);
  }

  h = mix64(h, <u64>gStats.memDefs);
  h = mix64(h, <u64>gStats.memUses);
  h = mix64(h, <u64>gStats.memPhis);
  h = mix64(h, <u64>gStats.eliminatedSameBlock);
  h = mix64(h, <u64>gStats.eliminatedCrossBlock);
  h = mix64(h, <u64>gStats.eliminatedLocalDead);
  for (let i: i32 = 0; i < gNumInsts; i++) {
    if (unchecked(instDead[i]) != 0) {
      h = mix64(h, <u64>(i + 1));
    }
  }
  return h;
}

export function benchmark(): u64 {
  // KAT 1: Diamond DSE must eliminate 3 dead stores while preserving exact simulation
  buildDiamondDseCase();
  const r0 = verifySoundness(2);
  if ((r0 >> 16) == 0xDEAD) return r0;
  const totalElim0 = gStats.eliminatedSameBlock + gStats.eliminatedCrossBlock + gStats.eliminatedLocalDead;
  if (totalElim0 != 3 || gStats.memPhis == 0) return 0xDEAD0001;

  // KAT 2: Load + Call barriers must preserve all stores (0 eliminated)
  buildBarrierCase();
  const r1 = verifySoundness(1);
  if ((r1 >> 16) == 0xDEAD) return r1;
  if (gStats.eliminatedSameBlock + gStats.eliminatedCrossBlock + gStats.eliminatedLocalDead != 0) {
    return 0xDEAD0002;
  }

  // KAT 3: Memcpy clobber + partial overwrite
  buildMemcpyChainCase(0);
  const r2 = verifySoundness(2);
  if ((r2 >> 16) == 0xDEAD) return r2;
  if (gStats.eliminatedCrossBlock < 2 || gStats.eliminatedLocalDead < 1 || gStats.eliminatedSameBlock < 1) {
    return 0xDEAD0003;
  }

  let h: u64 = 14695981039346656037;
  for (let pass: i32 = 0; pass < 4; pass++) {
    buildDiamondDseCase();
    h = mix64(h, verifySoundness(2));

    buildBarrierCase();
    h = mix64(h, verifySoundness(1));

    buildMemcpyChainCase(pass);
    h = mix64(h, verifySoundness(2));

    for (let g: i32 = 0; g < 6; g++) {
      buildProceduralCfg(<u32>(pass * 16 + g + 1));
      const rp = verifySoundness(4);
      if ((rp >> 16) == 0xDEAD) return rp;
      h = mix64(h, rp);
    }
  }

  return h;
}
