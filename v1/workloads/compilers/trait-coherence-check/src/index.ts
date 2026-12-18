import {
  TY_NONE,
  numImpls,
  resetArena,
  mkConcrete,
  mkVar,
  mkFundamental,
  mkGeneric,
  mkTuple,
  addTrait,
  addImpl,
  implIsNeg,
} from "./types";
import { checkOrphanRule, checkOverlap } from "./coherence";

const CRATE_CORE: i32 = 0;
const CRATE_ALLOC: i32 = 1;
const CRATE_SERDE: i32 = 2;
const CRATE_APP: i32 = 3;
const CRATE_PLUGIN: i32 = 4;

const FUND_REF: i32 = 1;
const FUND_BOX: i32 = 2;

function mix64(h: u64, v: u64): u64 {
  let x = h ^ v;
  x *= 0x100000001b3;
  x ^= x >> 33;
  x *= 0xff51afd7ed558ccd;
  x ^= x >> 33;
  return x;
}

function runGoldenSuite(digest: u64): u64 {
  resetArena();

  // Traits:
  const trDisplay = addTrait(CRATE_CORE, 0);
  const trFrom = addTrait(CRATE_CORE, 1);
  const trSerialize = addTrait(CRATE_SERDE, 0);
  const trSend = addTrait(CRATE_CORE, 0); // marker trait
  const trLocal = addTrait(CRATE_APP, 1);

  // Types:
  const tyI32 = mkConcrete(CRATE_CORE, 1);
  const tyStr = mkConcrete(CRATE_ALLOC, 2);
  const tyAppStruct = mkConcrete(CRATE_APP, 10);
  const tyAppCell = mkConcrete(CRATE_APP, 11);
  const tyPluginTy = mkConcrete(CRATE_PLUGIN, 20);
  const tyT = mkVar(0);
  const tyU = mkVar(1);

  // 0: Valid local impl for foreign trait: impl Display for AppStruct
  const i0 = addImpl(CRATE_APP, trDisplay, tyAppStruct, TY_NONE, 0, -1);
  // 1: Valid fundamental wrapper: impl<T> Serialize for Box<Vec<Local>> -> Box<LocalWrap<T>>
  const tyLocalWrapT = mkGeneric(CRATE_APP, 30, tyT, TY_NONE);
  const tyBoxLocalWrapT = mkFundamental(FUND_BOX, tyLocalWrapT);
  const i1 = addImpl(CRATE_APP, trSerialize, tyBoxLocalWrapT, TY_NONE, 0, -1);
  // 2: Orphan violation: impl<T> Display for T in CRATE_APP
  const i2 = addImpl(CRATE_APP, trDisplay, tyT, TY_NONE, 0, -1);
  // 3: Orphan violation: impl<T> From<AppStruct> for Vec<T> in CRATE_APP (uncovered T precedes AppStruct)
  const tyVecT = mkGeneric(CRATE_ALLOC, 40, tyT, TY_NONE);
  const i3 = addImpl(CRATE_APP, trFrom, tyVecT, tyAppStruct, 0, -1);
  // 4: Valid under RFC 2451: impl<T> From<Vec<T>> for Box<AppStruct> (AppStruct is local before T)
  const i4 = addImpl(CRATE_APP, trFrom, mkFundamental(FUND_BOX, tyAppStruct), tyVecT, 0, -1);
  // 5: Valid local trait blanket impl: impl<T> LocalTrait<T> for (T, i32)
  const i5 = addImpl(CRATE_APP, trLocal, mkTuple(tyT, tyI32), tyT, 0, -1);
  // 6: Orphan violation: impl Display for (String, PluginTy) in CRATE_APP
  const i6 = addImpl(CRATE_APP, trDisplay, mkTuple(tyStr, tyPluginTy), TY_NONE, 0, -1);

  // 7: Negative impl: impl !Send for AppCell
  addImpl(CRATE_APP, trSend, tyAppCell, TY_NONE, 1, -1);
  // 8: Blanket impl requiring Send: impl<T: Send> Display for T (in CRATE_CORE)
  const i8 = addImpl(CRATE_CORE, trDisplay, tyT, TY_NONE, 0, trSend);
  // 9: Concrete impl for AppCell (does NOT overlap i8 because !Send holds for AppCell!)
  const i9 = addImpl(CRATE_APP, trDisplay, tyAppCell, TY_NONE, 0, -1);
  // 10: Concrete impl for AppStruct (DOES overlap i8 because AppStruct does not have !Send!)
  // (already i0!)

  // 11 & 12: Occurs-check test: (T, Vec<T>) vs (U, U) -> must NOT overlap because U = Vec<U> fails occurs-check!
  const i11 = addImpl(CRATE_APP, trLocal, mkTuple(tyU, tyU), tyI32, 0, -1);
  const i12 = addImpl(CRATE_APP, trLocal, mkTuple(tyT, tyVecT), tyI32, 0, -1);

  if (!checkOrphanRule(i0)) return 0xDEAD0001;
  if (!checkOrphanRule(i1)) return 0xDEAD0002;
  if (checkOrphanRule(i2)) return 0xDEAD0003;
  if (checkOrphanRule(i3)) return 0xDEAD0004;
  if (!checkOrphanRule(i4)) return 0xDEAD0005;
  if (!checkOrphanRule(i5)) return 0xDEAD0006;
  if (checkOrphanRule(i6)) return 0xDEAD0007;

  // Overlap checks:
  if (checkOverlap(i8, i9)) return 0xDEAD0008; // negative impl disjointness!
  if (!checkOverlap(i8, i0)) return 0xDEAD0009; // blanket overlaps concrete!
  if (checkOverlap(i11, i12)) return 0xDEAD000A; // occurs-check prevents infinite type!
  if (!checkOverlap(i5, i11)) return 0xDEAD000B; // (T, i32) overlaps (U, U) via T=U=i32!

  // Also test i4 vs i3 on trFrom (must be disjoint since Box<AppStruct> != Vec<T>)
  if (checkOverlap(i3, i4)) return 0xDEAD000C;

  // Compute orphan/overlap summary over all impls
  let validCount: u64 = 0;
  let orphanErrs: u64 = 0;
  let overlaps: u64 = 0;
  for (let i: i32 = 0; i < numImpls; i++) {
    if (implIsNeg(i) == 1) continue;
    if (checkOrphanRule(i)) validCount++;
    else orphanErrs++;
    for (let j: i32 = i + 1; j < numImpls; j++) {
      if (implIsNeg(j) == 1) continue;
      if (checkOverlap(i, j)) overlaps++;
    }
  }

  digest = mix64(digest, validCount | (orphanErrs << 16) | (overlaps << 32));
  return digest;
}

function xorshift(s: u64): u64 {
  s ^= s << 13;
  s ^= s >> 7;
  s ^= s << 17;
  return s;
}

function genTerm(rngPtr: usize, crateHint: i32, depth: i32): i32 {
  let rng = xorshift(load<u64>(rngPtr));
  store<u64>(rngPtr, rng);
  const sel = <i32>(rng % 10);

  if (depth >= 2 || sel < 4) {
    if (sel == 0) return mkVar(<i32>((rng >> 8) % 3));
    const c = <i32>((rng >> 12) % 5);
    const tid = <i32>((rng >> 16) % 6);
    return mkConcrete(c, tid);
  }
  if (sel < 6) {
    const w = <i32>(1 + ((rng >> 8) & 1));
    return mkFundamental(w, genTerm(rngPtr, crateHint, depth + 1));
  }
  if (sel < 8) {
    const c = (sel == 6) ? crateHint : <i32>((rng >> 12) % 5);
    const ctor = <i32>((rng >> 16) % 4);
    return mkGeneric(c, ctor, genTerm(rngPtr, crateHint, depth + 1), TY_NONE);
  }
  return mkTuple(genTerm(rngPtr, crateHint, depth + 1), genTerm(rngPtr, crateHint, depth + 1));
}

export function benchmark(): u64 {
  let digest: u64 = 0xcbf29ce484222325;
  digest = runGoldenSuite(digest);
  if ((digest >> 16) == 0xDEAD) return digest;

  const rngBuf: usize = memory.data(8);
  store<u64>(rngBuf, 0x9e3779b97f4a7c15);

  for (let trial: i32 = 0; trial < 24; trial++) {
    resetArena();
    // 6 traits across 5 crates (trait 0 is marker)
    const markerTr = addTrait(CRATE_CORE, 0);
    for (let t: i32 = 1; t < 6; t++) {
      addTrait(t % 5, t & 1);
    }

    // Add 4 negative marker impls
    for (let n: i32 = 0; n < 4; n++) {
      const c = n % 5;
      addImpl(c, markerTr, mkConcrete(c, n), TY_NONE, 1, -1);
    }

    // Add 32 positive impls across crates
    for (let k: i32 = 0; k < 32; k++) {
      const r = xorshift(load<u64>(rngBuf));
      store<u64>(rngBuf, r);
      const cId = <i32>(r % 5);
      const tId = 1 + <i32>((r >> 8) % 5);
      const selfT = genTerm(rngBuf, cId, 0);
      const argT = (tId & 1) == 1 ? genTerm(rngBuf, cId, 1) : TY_NONE;
      const mReq = ((r >> 16) & 3) == 0 ? markerTr : -1;
      addImpl(cId, tId, selfT, argT, 0, mReq);
    }

    let okOrphan: u64 = 0;
    let badOrphan: u64 = 0;
    let overlaps: u64 = 0;
    for (let i: i32 = 0; i < numImpls; i++) {
      if (implIsNeg(i) == 1) continue;
      if (checkOrphanRule(i)) okOrphan++;
      else badOrphan++;
      for (let j: i32 = i + 1; j < numImpls; j++) {
        if (implIsNeg(j) == 1) continue;
        if (checkOverlap(i, j)) overlaps++;
      }
    }
    digest = mix64(digest, okOrphan | (badOrphan << 16) | (overlaps << 32) | (<u64>trial << 48));
  }

  return digest;
}
