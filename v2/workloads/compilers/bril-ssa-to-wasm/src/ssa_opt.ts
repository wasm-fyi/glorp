import {
  BrilOp,
  MAX_ARGS,
  MAX_BLOCKS,
  MAX_INSTRS,
  MAX_PHIS,
  MAX_VARS,
  addInstrRaw,
  allocSynthVar,
  blkDomDepth,
  blkEnd,
  blkIdom,
  blkPhiCount,
  blkPhiStart,
  blkPredCount,
  blkPreds,
  blkStart,
  blkSucc0,
  blkSucc1,
  fnArgCount,
  fnArgVars,
  fnBlkCount,
  fnBlkStart,
  gNumInstrs,
  getInstrArg,
  getPhiInBlk,
  instrArg0,
  instrArg1,
  instrArgCount,
  instrBlock,
  instrDead,
  instrDest,
  instrOp,
  instrVal,
  phiInstrIdx,
  phiVar,
  setInstrArg,
  setPhiInBlk,
} from "./bril_ir";

// Per-function SSA conversion, Local Value Numbering (LVN), and Trivial Dead Code Elimination (TDCE)

const domFrontier = new StaticArray<u32>(MAX_BLOCKS); // bitmask of frontier blocks (up to 32 blocks)
const varDefBlocks = new StaticArray<u32>(MAX_VARS);  // bitmask of blocks defining each var
const phiSlot = new StaticArray<i16>(MAX_BLOCKS * MAX_VARS); // phi instr idx or -1

// Rename stacks per original variable (fixed-depth stack of size 16 per var)
const STACK_DEPTH: i32 = 16;
const renameStack = new StaticArray<i16>(MAX_VARS * STACK_DEPTH);
const renameTop = new StaticArray<u8>(MAX_VARS);

// LVN table (per basic block, up to 64 entries)
const LVN_CAP: i32 = 64;
const lvnOp = new StaticArray<u8>(LVN_CAP);
const lvnA0 = new StaticArray<i32>(LVN_CAP);
const lvnA1 = new StaticArray<i32>(LVN_CAP);
const lvnConst = new StaticArray<i64>(LVN_CAP);
const lvnCanonicalVar = new StaticArray<i16>(LVN_CAP);
const varToVn = new StaticArray<i16>(MAX_VARS);
const varIsConst = new StaticArray<u8>(MAX_VARS);
const varConstVal = new StaticArray<i64>(MAX_VARS);
const varUsed = new StaticArray<u8>(MAX_VARS);

// Static buffers for rename & phi grouping (zero per-call allocation)
const renameSavedTops = new StaticArray<u8>(MAX_BLOCKS * MAX_VARS);
const tmpPhiVar = new StaticArray<i16>(MAX_PHIS);
const tmpPhiIdx = new StaticArray<i16>(MAX_PHIS);

function intersectDom(b1: i32, b2: i32, bStart: i32): i32 {
  let f1 = b1;
  let f2 = b2;
  let guard: i32 = 0;
  while (f1 != f2 && guard < 64) {
    guard++;
    while (f1 > f2) {
      const id = <i32>unchecked(blkIdom[f1]);
      if (id < bStart || id == f1) break;
      f1 = id;
    }
    while (f2 > f1) {
      const id = <i32>unchecked(blkIdom[f2]);
      if (id < bStart || id == f2) break;
      f2 = id;
    }
  }
  return f1;
}

export function computeDominators(fnIdx: i32): void {
  const bStart = <i32>unchecked(fnBlkStart[fnIdx]);
  const bCount = <i32>unchecked(fnBlkCount[fnIdx]);
  const bEnd = bStart + bCount;

  for (let b = bStart; b < bEnd; b++) {
    unchecked((blkIdom[b] = -1));
    unchecked((domFrontier[b] = 0));
  }
  unchecked((blkIdom[bStart] = <i16>bStart));

  // Iterative Cooper-Harvey-Kennedy dominator computation (in reverse-postorder / block order)
  let changed = true;
  let iter: i32 = 0;
  while (changed && iter < 32) {
    changed = false;
    iter++;
    for (let b = bStart + 1; b < bEnd; b++) {
      const pc = <i32>unchecked(blkPredCount[b]);
      let newIdom: i32 = -1;
      for (let k: i32 = 0; k < pc; k++) {
        const p = <i32>unchecked(blkPreds[b * 4 + k]);
        if (p >= bStart && unchecked(blkIdom[p]) >= 0) {
          if (newIdom < 0) newIdom = p;
          else newIdom = intersectDom(p, newIdom, bStart);
        }
      }
      if (newIdom >= 0 && newIdom != <i32>unchecked(blkIdom[b])) {
        unchecked((blkIdom[b] = <i16>newIdom));
        changed = true;
      }
    }
  }

  // Dominance frontiers
  for (let b = bStart; b < bEnd; b++) {
    const pc = <i32>unchecked(blkPredCount[b]);
    if (pc >= 2) {
      const idomB = <i32>unchecked(blkIdom[b]);
      for (let k: i32 = 0; k < pc; k++) {
        let runner = <i32>unchecked(blkPreds[b * 4 + k]);
        let guard: i32 = 0;
        while (runner >= bStart && runner != idomB && guard < 32) {
          guard++;
          unchecked((domFrontier[runner] |= 1 << (b - bStart)));
          const next = <i32>unchecked(blkIdom[runner]);
          if (next == runner || next < bStart) break;
          runner = next;
        }
      }
    }
  }
}

export class OptStats {
  phisInserted: i32 = 0;
  lvnFolded: i32 = 0;
  lvnEliminated: i32 = 0;
  tdceRemoved: i32 = 0;
  liveInstrsBefore: i32 = 0;
  liveInstrsAfter: i32 = 0;
}

@inline
function pushVar(origVar: i32, ssaVar: i16): void {
  const top = <i32>unchecked(renameTop[origVar]);
  if (top < STACK_DEPTH) {
    unchecked((renameStack[origVar * STACK_DEPTH + top] = ssaVar));
    unchecked((renameTop[origVar] = <u8>(top + 1)));
  }
}

@inline
function topVar(origVar: i32): i16 {
  const top = <i32>unchecked(renameTop[origVar]);
  if (top > 0) return unchecked(renameStack[origVar * STACK_DEPTH + (top - 1)]);
  return <i16>origVar;
}

function renameBlock(b: i32, bStart: i32, bEnd: i32, fnIdx: i32, depth: i32): void {
  // Save stack heights into static depth slot using bulk-memory copy
  const saveOff = (depth < MAX_BLOCKS ? depth : MAX_BLOCKS - 1) * MAX_VARS;
  memory.copy(changetype<usize>(renameSavedTops) + <usize>saveOff, changetype<usize>(renameTop), <usize>MAX_VARS);

  // 1. Rename Phi destinations in block b
  const phiS = <i32>unchecked(blkPhiStart[b]);
  const phiC = <i32>unchecked(blkPhiCount[b]);
  for (let p: i32 = 0; p < phiC; p++) {
    const origV = <i32>unchecked(phiVar[phiS + p]);
    const pi = <i32>unchecked(phiInstrIdx[phiS + p]);
    const fresh = allocSynthVar(<u32>(b * 31 + p));
    unchecked((instrDest[pi] = fresh));
    pushVar(origV, fresh);
  }

  // 2. Rename ordinary instructions in block b
  const s = <i32>unchecked(blkStart[b]);
  const e = <i32>unchecked(blkEnd[b]);
  for (let i = s; i < e; i++) {
    if (unchecked(instrDead[i]) != 0) continue;
    const op = <BrilOp>unchecked(instrOp[i]);
    if (op == BrilOp.Phi) continue;

    // Rename source args
    const ac = <i32>unchecked(instrArgCount[i]);
    for (let k: i32 = 0; k < ac; k++) {
      const av = <i32>getInstrArg(i, k);
      if (av >= 0 && av < MAX_VARS) {
        setInstrArg(i, k, topVar(av));
      }
    }

    // Rename dest
    const dst = <i32>unchecked(instrDest[i]);
    if (dst >= 0 && dst < MAX_VARS) {
      const fresh = allocSynthVar(<u32>(i * 131 + b));
      unchecked((instrDest[i] = fresh));
      pushVar(dst, fresh);
    }
  }

  // 3. Populate incoming Phi arguments in successor blocks
  for (let edge: i32 = 0; edge < 2; edge++) {
    const succ = edge == 0 ? <i32>unchecked(blkSucc0[b]) : <i32>unchecked(blkSucc1[b]);
    if (succ < bStart || succ >= bEnd) continue;
    if (edge == 1 && succ == <i32>unchecked(blkSucc0[b])) continue;

    const sPhiS = <i32>unchecked(blkPhiStart[succ]);
    const sPhiC = <i32>unchecked(blkPhiCount[succ]);
    for (let p: i32 = 0; p < sPhiC; p++) {
      const origV = <i32>unchecked(phiVar[sPhiS + p]);
      const pi = <i32>unchecked(phiInstrIdx[sPhiS + p]);
      const slot = <i32>unchecked(instrArgCount[pi]);
      if (slot < 4) {
        setInstrArg(pi, slot, topVar(origV));
        setPhiInBlk(pi, slot, <i16>b);
        unchecked((instrArgCount[pi] = <u8>(slot + 1)));
      }
    }
  }

  // 4. Recurse on dominator-tree children
  for (let child = bStart; child < bEnd; child++) {
    if (child != b && <i32>unchecked(blkIdom[child]) == b) {
      renameBlock(child, bStart, bEnd, fnIdx, depth + 1);
    }
  }

  // Restore stack heights using bulk-memory copy
  memory.copy(changetype<usize>(renameTop), changetype<usize>(renameSavedTops) + <usize>saveOff, <usize>MAX_VARS);
}

export function runLvnOnBlock(b: i32, stats: OptStats): void {
  let lvnCount: i32 = 0;
  for (let i: i32 = 0; i < MAX_VARS; i++) {
    unchecked((varToVn[i] = -1));
    unchecked((varIsConst[i] = 0));
  }

  const s = <i32>unchecked(blkStart[b]);
  const e = <i32>unchecked(blkEnd[b]);

  for (let i = s; i < e; i++) {
    if (unchecked(instrDead[i]) != 0) continue;
    const op = <BrilOp>unchecked(instrOp[i]);
    const dst = <i32>unchecked(instrDest[i]);
    if (dst < 0 || op == BrilOp.Jmp || op == BrilOp.Br || op == BrilOp.Ret || op == BrilOp.Phi || op == BrilOp.Call) {
      continue;
    }

    if (op == BrilOp.Const) {
      const val = unchecked(instrVal[i]);
      unchecked((varIsConst[dst] = 1));
      unchecked((varConstVal[dst] = val));
      // Check if same constant already numbered
      let found: i32 = -1;
      for (let k: i32 = 0; k < lvnCount; k++) {
        if (unchecked(lvnOp[k]) == <u8>BrilOp.Const && unchecked(lvnConst[k]) == val) {
          found = k;
          break;
        }
      }
      if (found >= 0) {
        unchecked((instrOp[i] = <u8>BrilOp.Id));
        unchecked((instrArgCount[i] = 1));
        unchecked((instrArg0[i] = unchecked(lvnCanonicalVar[found])));
        unchecked((varToVn[dst] = <i16>found));
        stats.lvnEliminated++;
      } else if (lvnCount < LVN_CAP) {
        unchecked((lvnOp[lvnCount] = <u8>BrilOp.Const));
        unchecked((lvnConst[lvnCount] = val));
        unchecked((lvnCanonicalVar[lvnCount] = <i16>dst));
        unchecked((varToVn[dst] = <i16>lvnCount));
        lvnCount++;
      }
      continue;
    }

    const a0 = <i32>unchecked(instrArg0[i]);
    const a1 = <i32>unchecked(instrArg1[i]);
    const isC0 = a0 >= 0 && unchecked(varIsConst[a0]) != 0;
    const isC1 = a1 >= 0 && unchecked(varIsConst[a1]) != 0;
    const c0 = isC0 ? unchecked(varConstVal[a0]) : 0;
    const c1 = isC1 ? unchecked(varConstVal[a1]) : 0;

    // Constant folding
    if (op == BrilOp.Id) {
      if (isC0) {
        unchecked((instrOp[i] = <u8>BrilOp.Const));
        unchecked((instrVal[i] = c0));
        unchecked((instrArgCount[i] = 0));
        unchecked((varIsConst[dst] = 1));
        unchecked((varConstVal[dst] = c0));
        stats.lvnFolded++;
      } else if (a0 >= 0 && unchecked(varToVn[a0]) >= 0) {
        unchecked((varToVn[dst] = unchecked(varToVn[a0])));
      }
      continue;
    }

    if (isC0 && isC1) {
      let folded: i64 = 0;
      let canFold = true;
      if (op == BrilOp.Add) folded = c0 + c1;
      else if (op == BrilOp.Sub) folded = c0 - c1;
      else if (op == BrilOp.Mul) folded = c0 * c1;
      else if (op == BrilOp.Div && c1 != 0) folded = c0 / c1;
      else if (op == BrilOp.Eq) folded = c0 == c1 ? 1 : 0;
      else if (op == BrilOp.Lt) folded = c0 < c1 ? 1 : 0;
      else if (op == BrilOp.Gt) folded = c0 > c1 ? 1 : 0;
      else if (op == BrilOp.Le) folded = c0 <= c1 ? 1 : 0;
      else if (op == BrilOp.Ge) folded = c0 >= c1 ? 1 : 0;
      else canFold = false;

      if (canFold) {
        unchecked((instrOp[i] = <u8>BrilOp.Const));
        unchecked((instrVal[i] = folded));
        unchecked((instrArgCount[i] = 0));
        unchecked((varIsConst[dst] = 1));
        unchecked((varConstVal[dst] = folded));
        stats.lvnFolded++;
        continue;
      }
    }

    // Algebraic identities
    if (op == BrilOp.Add && isC1 && c1 == 0) {
      unchecked((instrOp[i] = <u8>BrilOp.Id));
      unchecked((instrArgCount[i] = 1));
      stats.lvnFolded++;
      continue;
    }
    if (op == BrilOp.Mul && isC1 && c1 == 1) {
      unchecked((instrOp[i] = <u8>BrilOp.Id));
      unchecked((instrArgCount[i] = 1));
      stats.lvnFolded++;
      continue;
    }
    if (op == BrilOp.Sub && a0 == a1 && a0 >= 0) {
      unchecked((instrOp[i] = <u8>BrilOp.Const));
      unchecked((instrVal[i] = 0));
      unchecked((instrArgCount[i] = 0));
      unchecked((varIsConst[dst] = 1));
      unchecked((varConstVal[dst] = 0));
      stats.lvnFolded++;
      continue;
    }

    // Canonicalize commutative ops by VN / var id
    let vn0 = a0 >= 0 && unchecked(varToVn[a0]) >= 0 ? <i32>unchecked(varToVn[a0]) : (1000 + a0);
    let vn1 = a1 >= 0 && unchecked(varToVn[a1]) >= 0 ? <i32>unchecked(varToVn[a1]) : (1000 + a1);
    if (op == BrilOp.Add || op == BrilOp.Mul || op == BrilOp.Eq || op == BrilOp.And || op == BrilOp.Or) {
      if (vn1 < vn0) {
        const tmp = vn0;
        vn0 = vn1;
        vn1 = tmp;
      }
    }

    let found: i32 = -1;
    for (let k: i32 = 0; k < lvnCount; k++) {
      if (
        unchecked(lvnOp[k]) == <u8>op &&
        unchecked(lvnA0[k]) == vn0 &&
        unchecked(lvnA1[k]) == vn1
      ) {
        found = k;
        break;
      }
    }
    if (found >= 0) {
      unchecked((instrOp[i] = <u8>BrilOp.Id));
      unchecked((instrArgCount[i] = 1));
      unchecked((instrArg0[i] = unchecked(lvnCanonicalVar[found])));
      unchecked((varToVn[dst] = <i16>found));
      stats.lvnEliminated++;
    } else if (lvnCount < LVN_CAP) {
      unchecked((lvnOp[lvnCount] = <u8>op));
      unchecked((lvnA0[lvnCount] = vn0));
      unchecked((lvnA1[lvnCount] = vn1));
      unchecked((lvnCanonicalVar[lvnCount] = <i16>dst));
      unchecked((varToVn[dst] = <i16>lvnCount));
      lvnCount++;
    }
  }
}

export function runTdce(fnIdx: i32, stats: OptStats): void {
  const bStart = <i32>unchecked(fnBlkStart[fnIdx]);
  const bEnd = bStart + <i32>unchecked(fnBlkCount[fnIdx]);

  let changed = true;
  while (changed) {
    changed = false;
    memory.fill(changetype<usize>(varUsed), 0, <usize>MAX_VARS);

    // Mark all used variables in live instructions and Phis
    for (let b = bStart; b < bEnd; b++) {
      const phiS = <i32>unchecked(blkPhiStart[b]);
      const phiC = <i32>unchecked(blkPhiCount[b]);
      for (let p: i32 = 0; p < phiC; p++) {
        const pi = <i32>unchecked(phiInstrIdx[phiS + p]);
        if (unchecked(instrDead[pi]) != 0) continue;
        const ac = <i32>unchecked(instrArgCount[pi]);
        for (let k: i32 = 0; k < ac; k++) {
          const av = <i32>getInstrArg(pi, k);
          if (av >= 0 && av < MAX_VARS) unchecked((varUsed[av] = 1));
        }
      }

      const s = <i32>unchecked(blkStart[b]);
      const e = <i32>unchecked(blkEnd[b]);
      for (let i = s; i < e; i++) {
        if (unchecked(instrDead[i]) != 0) continue;
        const ac = <i32>unchecked(instrArgCount[i]);
        for (let k: i32 = 0; k < ac; k++) {
          const av = <i32>getInstrArg(i, k);
          if (av >= 0 && av < MAX_VARS) unchecked((varUsed[av] = 1));
        }
      }
    }

    // Eliminate pure instructions whose destination is never used
    for (let b = bStart; b < bEnd; b++) {
      const phiS = <i32>unchecked(blkPhiStart[b]);
      const phiC = <i32>unchecked(blkPhiCount[b]);
      for (let p: i32 = 0; p < phiC; p++) {
        const pi = <i32>unchecked(phiInstrIdx[phiS + p]);
        if (unchecked(instrDead[pi]) != 0) continue;
        const dst = <i32>unchecked(instrDest[pi]);
        if (dst >= 0 && unchecked(varUsed[dst]) == 0) {
          unchecked((instrDead[pi] = 1));
          stats.tdceRemoved++;
          changed = true;
        }
      }

      const s = <i32>unchecked(blkStart[b]);
      const e = <i32>unchecked(blkEnd[b]);
      for (let i = s; i < e; i++) {
        if (unchecked(instrDead[i]) != 0) continue;
        const op = <BrilOp>unchecked(instrOp[i]);
        if (op == BrilOp.Jmp || op == BrilOp.Br || op == BrilOp.Ret || op == BrilOp.Call) continue;
        const dst = <i32>unchecked(instrDest[i]);
        if (dst >= 0 && unchecked(varUsed[dst]) == 0) {
          unchecked((instrDead[i] = 1));
          stats.tdceRemoved++;
          changed = true;
        }
      }
    }
  }
}

export function optimizeFunctionSSA(fnIdx: i32, stats: OptStats): void {
  const bStart = <i32>unchecked(fnBlkStart[fnIdx]);
  const bCount = <i32>unchecked(fnBlkCount[fnIdx]);
  const bEnd = bStart + bCount;

  let before: i32 = 0;
  for (let b = bStart; b < bEnd; b++) {
    before += <i32>(unchecked(blkEnd[b]) - unchecked(blkStart[b]));
    unchecked((blkPhiStart[b] = 0));
    unchecked((blkPhiCount[b] = 0));
  }
  stats.liveInstrsBefore = before;

  computeDominators(fnIdx);

  // Collect variable definitions per block
  memory.fill(changetype<usize>(varDefBlocks), 0, <usize>(MAX_VARS * 4));
  for (let b = bStart; b < bEnd; b++) {
    const s = <i32>unchecked(blkStart[b]);
    const e = <i32>unchecked(blkEnd[b]);
    for (let i = s; i < e; i++) {
      const dst = <i32>unchecked(instrDest[i]);
      if (dst >= 0 && dst < MAX_VARS) {
        unchecked((varDefBlocks[dst] |= 1 << (b - bStart)));
      }
    }
  }

  // Insert Phi nodes at Iterated Dominance Frontier (IDF)
  let totalPhis: i32 = 0;
  for (let v: i32 = 0; v < MAX_VARS; v++) {
    const defs = unchecked(varDefBlocks[v]);
    if (defs == 0) continue;
    let work = defs;
    let hasPhi: u32 = 0;

    while (work != 0) {
      const bit = ctz(work);
      work &= work - 1;
      const b = bStart + <i32>bit;
      let df = unchecked(domFrontier[b]);
      while (df != 0) {
        const fBit = ctz(df);
        df &= df - 1;
        const fBlk = bStart + <i32>fBit;
        if ((hasPhi & (1 << fBit)) == 0 && totalPhis < MAX_PHIS) {
          hasPhi |= 1 << fBit;
          const pi = addInstrRaw(<u8>BrilOp.Phi, <i16>v, 0, -1, -1, 0, -1, -1, <i16>fBlk);
          if (pi >= 0) {
            if (unchecked(blkPhiCount[fBlk]) == 0) {
              unchecked((blkPhiStart[fBlk] = <i16>totalPhis));
            }
            // Note: to keep block phi lists contiguous, only track if contiguous or scan;
            // Let's keep phiVar/phiInstrIdx scanned or grouped per block below!
            unchecked((phiVar[totalPhis] = <i16>v));
            unchecked((phiInstrIdx[totalPhis] = <i16>pi));
            totalPhis++;
            stats.phisInserted++;
          }
          if ((defs & (1 << fBit)) == 0) {
            work |= 1 << fBit;
          }
        }
      }
    }
  }

  // Group phis contiguously per block for fast lookup during rename
  if (totalPhis > 0) {
    let cursor: i32 = 0;
    for (let b = bStart; b < bEnd; b++) {
      unchecked((blkPhiStart[b] = <i16>cursor));
      let cnt: u8 = 0;
      for (let p: i32 = 0; p < totalPhis; p++) {
        const pi = <i32>unchecked(phiInstrIdx[p]);
        if (<i32>unchecked(instrBlock[pi]) == b) {
          unchecked((tmpPhiVar[cursor] = unchecked(phiVar[p])));
          unchecked((tmpPhiIdx[cursor] = <i16>pi));
          cursor++;
          cnt++;
        }
      }
      unchecked((blkPhiCount[b] = cnt));
    }
    memory.copy(changetype<usize>(phiVar), changetype<usize>(tmpPhiVar), <usize>(cursor * 2));
    memory.copy(changetype<usize>(phiInstrIdx), changetype<usize>(tmpPhiIdx), <usize>(cursor * 2));
  }

  // Rename variables to SSA form starting at entry block
  memory.fill(changetype<usize>(renameTop), 0, <usize>MAX_VARS);
  const argc = <i32>unchecked(fnArgCount[fnIdx]);
  for (let k: i32 = 0; k < argc; k++) {
    const av = <i32>unchecked(fnArgVars[fnIdx * MAX_ARGS + k]);
    pushVar(av, <i16>av);
  }
  renameBlock(bStart, bStart, bEnd, fnIdx, 0);

  // Run LVN on every block
  for (let b = bStart; b < bEnd; b++) {
    runLvnOnBlock(b, stats);
  }

  // Run TDCE fixpoint
  runTdce(fnIdx, stats);

  let after: i32 = 0;
  for (let b = bStart; b < bEnd; b++) {
    const s = <i32>unchecked(blkStart[b]);
    const e = <i32>unchecked(blkEnd[b]);
    for (let i = s; i < e; i++) {
      if (unchecked(instrDead[i]) == 0) after++;
    }
  }
  stats.liveInstrsAfter = after;
}

export function getBlkPhiCount(b: i32): i32 {
  return <i32>unchecked(blkPhiCount[b]);
}

export function getBlkPhiInstr(b: i32, idx: i32): i32 {
  const s = <i32>unchecked(blkPhiStart[b]);
  return <i32>unchecked(phiInstrIdx[s + idx]);
}
