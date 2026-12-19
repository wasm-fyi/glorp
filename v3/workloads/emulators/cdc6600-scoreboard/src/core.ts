// CDC 6600 Thornton Scoreboard 4-Stage Pipeline & Functional Unit Execution Engine

import {
  MASK_60,
  SIGN_60,
  MASK_18,
  REG_X_BASE,
  REG_A_BASE,
  REG_B_BASE,
  UNIT_BRANCH,
  UNIT_BOOL,
  UNIT_SHIFT,
  UNIT_LADD,
  UNIT_FADD,
  UNIT_MUL1,
  UNIT_MUL2,
  UNIT_DIV,
  UNIT_INC1,
  UNIT_INC2,
  UNIT_COUNT,
  STAGE_FREE,
  STAGE_READ_WAIT,
  STAGE_EXEC,
  STAGE_WRITE_WAIT,
  unitBusyPtr,
  unitStagePtr,
  unitOpPtr,
  unitFiPtr,
  unitFi2Ptr,
  unitFjPtr,
  unitFkPtr,
  unitQjPtr,
  unitQkPtr,
  unitRjPtr,
  unitRkPtr,
  unitRemCyclesPtr,
  unitImmPtr,
  unitPcPtr,
  unitAuxPtr,
  unitOpJPtr,
  unitOpKPtr,
  unitResPtr,
  unitRes2Ptr,
  resultUnitPtr,
  cmPtr,
  cpuPc,
  cpuHalted,
  branchPending,
  setCpuPc,
  setCpuHalted,
  setBranchPending,
  addStatCycles,
  addStatIssued,
  addStatRetired,
  addStatRawStalls,
  addStatWarStalls,
  addStatWawStalls,
  addStatStructStalls,
  addStatBranchStalls,
  addStatAImpliedReads,
  addStatAImpliedWrites,
  addStatSimdScore,
  readReg60,
  writeReg60,
} from "./state";

import {
  OP_HLT,
  OP_NOP,
  OP_ZR,
  OP_NZ,
  OP_PL,
  OP_NG,
  OP_EQB,
  OP_NEB,
  OP_JP,
  OP_BXI,
  OP_BXN,
  OP_BXA,
  OP_BXO,
  OP_BXX,
  OP_LX,
  OP_AX,
  OP_MX,
  OP_IX,
  OP_IXD,
  OP_FX,
  OP_FXD,
  OP_DX,
  OP_UX,
  OP_FXQ,
  OP_REM,
  OP_SA_K,
  OP_SA_B,
  OP_SA_X,
  OP_SB_K,
  OP_SB_A,
  OP_SX_B,
} from "./isa";

import {
  simdCheckWarHazard,
  simdClearRawDependencies,
  simdTickExecUnits,
  simdComputeCycleActivityScore,
} from "./scoreboard_simd";

import { anyPpuActive, stepBarrelRing } from "./ppu";

@inline
function sext60(v: u64): i64 {
  return (<i64>((v & MASK_60) << 4)) >> 4;
}

@inline
function sext18(v: i32): i32 {
  return (v << 14) >> 14;
}

@inline
function sext18to60(v: i32): u64 {
  const s: i64 = <i64>sext18(v);
  return <u64>s & MASK_60;
}

@inline
function rotl60(v: u64, sh: i32): u64 {
  const val = v & MASK_60;
  const s = sh % 60;
  if (s <= 0) return val;
  return ((val << s) | (val >> (60 - s))) & MASK_60;
}

@inline
function ashr60(v: u64, sh: i32): u64 {
  const s = sh >= 60 ? 59 : (sh < 0 ? 0 : sh);
  return <u64>(sext60(v) >> s) & MASK_60;
}

@inline
function leftMask60(cnt: i32): u64 {
  if (cnt <= 0) return 0;
  if (cnt >= 60) return MASK_60;
  return (MASK_60 << (60 - cnt)) & MASK_60;
}

function getUnitLatency(unit: i32, aux: i32): i32 {
  if (unit == UNIT_BRANCH) return 6;
  if (unit == UNIT_BOOL) return 3;
  if (unit == UNIT_SHIFT) return 3;
  if (unit == UNIT_LADD) return 3;
  if (unit == UNIT_FADD) return 4;
  if (unit == UNIT_MUL1 || unit == UNIT_MUL2) return 10;
  if (unit == UNIT_DIV) return 29;
  // Increment units: 3 cycles base, 5 cycles with CM read/write side effect
  return aux != 0 ? 5 : 3;
}

function computeUnitResult(u: i32): void {
  const off4: usize = <usize>u << 2;
  const off8: usize = <usize>u << 3;
  const op  = load<i32>(unitOpPtr + off4);
  const imm = load<i32>(unitImmPtr + off4);
  const aux = load<i32>(unitAuxPtr + off4);
  const pc  = load<i32>(unitPcPtr + off4);
  const opJ = load<u64>(unitOpJPtr + off8) & MASK_60;
  const opK = load<u64>(unitOpKPtr + off8) & MASK_60;

  let res: u64 = 0;
  let res2: u64 = 0;

  if (u == UNIT_BRANCH) {
    let taken: bool = false;
    let target: i32 = imm;
    if (op == OP_ZR) {
      taken = (opJ == 0);
    } else if (op == OP_NZ) {
      taken = (opJ != 0);
    } else if (op == OP_PL) {
      taken = ((opJ & SIGN_60) == 0);
    } else if (op == OP_NG) {
      taken = ((opJ & SIGN_60) != 0);
    } else if (op == OP_EQB) {
      taken = ((opJ & MASK_18) == (opK & MASK_18));
    } else if (op == OP_NEB) {
      taken = ((opJ & MASK_18) != (opK & MASK_18));
    } else if (op == OP_JP) {
      taken = true;
      target = <i32>((<i32>(opJ & MASK_18) + sext18(imm)) & MASK_18);
    }
    res = taken ? <u64>target : <u64>(pc + 1);
  } else if (u == UNIT_BOOL) {
    if (op == OP_BXI) {
      res = opJ;
    } else if (op == OP_BXN) {
      res = (~opK) & MASK_60;
    } else if (op == OP_BXA) {
      res = opJ & opK;
    } else if (op == OP_BXO) {
      res = opJ | opK;
    } else if (op == OP_BXX) {
      res = opJ ^ opK;
    }
  } else if (u == UNIT_SHIFT) {
    const sh = imm & 63;
    if (op == OP_LX) {
      res = rotl60(opJ, sh);
    } else if (op == OP_AX) {
      res = ashr60(opJ, sh);
    } else if (op == OP_MX) {
      res = leftMask60(sh);
    }
  } else if (u == UNIT_LADD) {
    const a = sext60(opJ);
    const b = sext60(opK);
    res = <u64>(op == OP_IX ? (a + b) : (a - b)) & MASK_60;
  } else if (u == UNIT_FADD) {
    const a = sext60(opJ);
    const b = sext60(opK);
    res = <u64>(op == OP_FX ? (a + b) : (a - b)) & MASK_60;
  } else if (u == UNIT_MUL1 || u == UNIT_MUL2) {
    const a = sext60(opJ);
    const b = sext60(opK);
    if (op == OP_DX) {
      res = <u64>(a * b) & MASK_60;
    } else {
      // Scaled multiply (Q12)
      res = <u64>((a * b) >> 12) & MASK_60;
    }
  } else if (u == UNIT_DIV) {
    const a = sext60(opJ);
    const b = sext60(opK);
    if (b == 0) {
      res = op == OP_FXQ ? MASK_60 : 0;
    } else {
      res = <u64>(op == OP_FXQ ? (a / b) : (a % b)) & MASK_60;
    }
  } else if (u == UNIT_INC1 || u == UNIT_INC2) {
    if (op == OP_SA_K || op == OP_SA_B) {
      const addr = <u64>((<i32>(opJ & MASK_18) + sext18(imm)) & MASK_18);
      res = addr;
      if (aux == 1) {
        // A1..A5 side effect: Central Memory read -> X[i]
        res2 = load<u64>(cmPtr + (<usize>(addr & 0xFFF) << 3)) & MASK_60;
      } else if (aux == 2) {
        // A6..A7 side effect: save latched X[i] for writeback store
        res2 = opK;
      }
    } else if (op == OP_SA_X) {
      const addr = <u64>((<i32>(opJ & MASK_18) + <i32>(opK & MASK_18)) & MASK_18);
      res = addr;
      if (aux == 1) {
        res2 = load<u64>(cmPtr + (<usize>(addr & 0xFFF) << 3)) & MASK_60;
      } else if (aux == 2) {
        // Read X[i] directly at writeback? Wait: for OP_SA_X with A6..A7, X[i] was read when aux==2
        const fi = load<i32>(unitFiPtr + off4);
        const xReg = fi - REG_A_BASE;
        res2 = readReg60(REG_X_BASE + xReg);
      }
    } else if (op == OP_SB_K || op == OP_SB_A) {
      res = <u64>((<i32>(opJ & MASK_18) + sext18(imm)) & MASK_18);
    } else if (op == OP_SX_B) {
      res = sext18to60(<i32>(opJ & MASK_18) + sext18(imm));
    }
  }

  store<u64>(unitResPtr + off8, res);
  store<u64>(unitRes2Ptr + off8, res2);
}

// Stage 4: Write Result (checks WAR hazard via Relaxed-SIMD before committing)
function stageWriteResult(): void {
  for (let u: i32 = 0; u < UNIT_COUNT; u++) {
    const off4: usize = <usize>u << 2;
    if (load<i32>(unitBusyPtr + off4) == 0) continue;
    if (load<i32>(unitStagePtr + off4) != STAGE_WRITE_WAIT) continue;

    const fi  = load<i32>(unitFiPtr + off4);
    const fi2 = load<i32>(unitFi2Ptr + off4);

    if (fi >= 0) {
      if (simdCheckWarHazard(fi, fi2, u) != 0) {
        addStatWarStalls(1);
        continue;
      }
    }

    const off8: usize = <usize>u << 3;
    const res  = load<u64>(unitResPtr + off8);
    const res2 = load<u64>(unitRes2Ptr + off8);
    const aux  = load<i32>(unitAuxPtr + off4);

    if (u == UNIT_BRANCH) {
      setCpuPc(<i32>res);
      setBranchPending(false);
    } else {
      if (fi >= 0) {
        writeReg60(fi, res);
        store<i32>(resultUnitPtr + (<usize>fi << 2), -1);
      }
      if (fi2 >= 0) {
        writeReg60(fi2, res2);
        store<i32>(resultUnitPtr + (<usize>fi2 << 2), -1);
      }
      if (aux == 1) {
        addStatAImpliedReads(1);
      } else if (aux == 2) {
        const cmAddr = <i32>(res & 0xFFF);
        store<u64>(cmPtr + (<usize>cmAddr << 3), res2 & MASK_60);
        addStatAImpliedWrites(1);
      }
    }

    simdClearRawDependencies(u);
    store<i32>(unitBusyPtr + off4, 0);
    store<i32>(unitStagePtr + off4, STAGE_FREE);
    store<i32>(unitFiPtr + off4, -1);
    store<i32>(unitFi2Ptr + off4, -1);
    store<i32>(unitFjPtr + off4, -1);
    store<i32>(unitFkPtr + off4, -1);
    store<i32>(unitQjPtr + off4, -1);
    store<i32>(unitQkPtr + off4, -1);
    store<i32>(unitRjPtr + off4, 0);
    store<i32>(unitRkPtr + off4, 0);
    addStatRetired(1);
  }
}

// Stage 3: Execute (ticks all active STAGE_EXEC units in SIMD)
function stageExec(): void {
  const doneMask = simdTickExecUnits();
  if (doneMask == 0) return;

  for (let u: i32 = 0; u < UNIT_COUNT; u++) {
    if (((doneMask >> u) & 1) != 0) {
      computeUnitResult(u);
      store<i32>(unitStagePtr + (<usize>u << 2), STAGE_WRITE_WAIT);
    }
  }
}

// Stage 2: Read Operands (checks RAW hazard: both Rj==1 and Rk==1)
function stageReadOperands(): void {
  for (let u: i32 = 0; u < UNIT_COUNT; u++) {
    const off4: usize = <usize>u << 2;
    if (load<i32>(unitBusyPtr + off4) == 0) continue;
    if (load<i32>(unitStagePtr + off4) != STAGE_READ_WAIT) continue;

    const rj = load<i32>(unitRjPtr + off4);
    const rk = load<i32>(unitRkPtr + off4);
    if (rj == 0 || rk == 0) {
      addStatRawStalls(1);
      continue;
    }

    const fj = load<i32>(unitFjPtr + off4);
    const fk = load<i32>(unitFkPtr + off4);
    const off8: usize = <usize>u << 3;
    store<u64>(unitOpJPtr + off8, readReg60(fj));
    store<u64>(unitOpKPtr + off8, readReg60(fk));

    // Mark operands consumed so WAR hazard is released!
    store<i32>(unitRjPtr + off4, 0);
    store<i32>(unitRkPtr + off4, 0);

    const aux = load<i32>(unitAuxPtr + off4);
    store<i32>(unitRemCyclesPtr + off4, getUnitLatency(u, aux));
    store<i32>(unitStagePtr + off4, STAGE_EXEC);
  }
}

function selectFunctionalUnit(fm: i32): i32 {
  if (fm >= OP_ZR && fm <= OP_JP) {
    return load<i32>(unitBusyPtr + (<usize>UNIT_BRANCH << 2)) == 0 ? UNIT_BRANCH : -1;
  }
  if (fm >= OP_BXI && fm <= OP_BXX) {
    return load<i32>(unitBusyPtr + (<usize>UNIT_BOOL << 2)) == 0 ? UNIT_BOOL : -1;
  }
  if (fm >= OP_LX && fm <= OP_MX) {
    return load<i32>(unitBusyPtr + (<usize>UNIT_SHIFT << 2)) == 0 ? UNIT_SHIFT : -1;
  }
  if (fm == OP_IX || fm == OP_IXD) {
    return load<i32>(unitBusyPtr + (<usize>UNIT_LADD << 2)) == 0 ? UNIT_LADD : -1;
  }
  if (fm == OP_FX || fm == OP_FXD) {
    return load<i32>(unitBusyPtr + (<usize>UNIT_FADD << 2)) == 0 ? UNIT_FADD : -1;
  }
  if (fm == OP_DX || fm == OP_UX) {
    if (load<i32>(unitBusyPtr + (<usize>UNIT_MUL1 << 2)) == 0) return UNIT_MUL1;
    if (load<i32>(unitBusyPtr + (<usize>UNIT_MUL2 << 2)) == 0) return UNIT_MUL2;
    return -1;
  }
  if (fm == OP_FXQ || fm == OP_REM) {
    return load<i32>(unitBusyPtr + (<usize>UNIT_DIV << 2)) == 0 ? UNIT_DIV : -1;
  }
  if (fm >= OP_SA_K && fm <= OP_SX_B) {
    if (load<i32>(unitBusyPtr + (<usize>UNIT_INC1 << 2)) == 0) return UNIT_INC1;
    if (load<i32>(unitBusyPtr + (<usize>UNIT_INC2 << 2)) == 0) return UNIT_INC2;
    return -1;
  }
  return -1;
}

// Stage 1: Issue (checks Structural & WAW hazards)
function stageIssue(): void {
  if (cpuHalted) return;
  if (branchPending) {
    addStatBranchStalls(1);
    return;
  }

  const pc = cpuPc;
  const cmWord = load<u64>(cmPtr + (<usize>(pc >> 1) << 3));
  const instr: u32 = ((pc & 1) == 0)
    ? <u32>((cmWord >> 30) & 0x3FFFFFFF)
    : <u32>(cmWord & 0x3FFFFFFF);

  const fm  = <i32>((instr >> 24) & 0x3F);
  const ri  = <i32>((instr >> 21) & 7);
  const rj  = <i32>((instr >> 18) & 7);
  const imm = <i32>(instr & MASK_18);
  const rk  = imm & 7;

  if (fm == OP_HLT) {
    setCpuHalted(true);
    return;
  }
  if (fm == OP_NOP) {
    setCpuPc(pc + 1);
    return;
  }

  const u = selectFunctionalUnit(fm);
  if (u < 0) {
    addStatStructStalls(1);
    return;
  }

  let fi: i32  = -1;
  let fi2: i32 = -1;
  let fj: i32  = -1;
  let fk: i32  = -1;
  let aux: i32 = 0;

  if (u == UNIT_BRANCH) {
    if (fm == OP_EQB || fm == OP_NEB) {
      fj = (ri == 0) ? -1 : (REG_B_BASE + ri);
      fk = (rj == 0) ? -1 : (REG_B_BASE + rj);
    } else if (fm == OP_JP) {
      fj = (ri == 0) ? -1 : (REG_B_BASE + ri);
    } else {
      fj = REG_X_BASE + rj;
    }
  } else if (u == UNIT_BOOL) {
    fi = REG_X_BASE + ri;
    if (fm == OP_BXI) {
      fj = REG_X_BASE + rj;
    } else if (fm == OP_BXN) {
      fk = REG_X_BASE + rk;
    } else {
      fj = REG_X_BASE + rj;
      fk = REG_X_BASE + rk;
    }
  } else if (u == UNIT_SHIFT) {
    fi = REG_X_BASE + ri;
    if (fm != OP_MX) {
      fj = REG_X_BASE + rj;
    }
  } else if (u == UNIT_LADD || u == UNIT_FADD || u == UNIT_MUL1 || u == UNIT_MUL2 || u == UNIT_DIV) {
    fi = REG_X_BASE + ri;
    fj = REG_X_BASE + rj;
    fk = REG_X_BASE + rk;
  } else {
    // Increment units
    if (fm == OP_SA_K || fm == OP_SA_B || fm == OP_SA_X) {
      fi = REG_A_BASE + ri;
      if (fm == OP_SA_K) {
        fj = REG_A_BASE + rj;
      } else if (fm == OP_SA_B) {
        fj = (rj == 0) ? -1 : (REG_B_BASE + rj);
      } else {
        fj = REG_X_BASE + rj;
        fk = (rk == 0) ? -1 : (REG_B_BASE + rk);
      }
      if (ri >= 1 && ri <= 5) {
        fi2 = REG_X_BASE + ri;
        aux = 1; // Implied CM read -> X[i]
      } else if (ri >= 6) {
        aux = 2; // Implied CM store <- X[i]
        if (fm != OP_SA_X) {
          fk = REG_X_BASE + ri;
        }
      }
    } else if (fm == OP_SB_K || fm == OP_SB_A) {
      fi = (ri == 0) ? -1 : (REG_B_BASE + ri);
      if (fm == OP_SB_K) {
        fj = (rj == 0) ? -1 : (REG_B_BASE + rj);
      } else {
        fj = REG_A_BASE + rj;
      }
    } else if (fm == OP_SX_B) {
      fi = REG_X_BASE + ri;
      fj = (rj == 0) ? -1 : (REG_B_BASE + rj);
    }
  }

  // WAW Hazard check: destination register already reserved by an active unit!
  if (fi >= 0 && load<i32>(resultUnitPtr + (<usize>fi << 2)) != -1) {
    addStatWawStalls(1);
    return;
  }
  if (fi2 >= 0 && load<i32>(resultUnitPtr + (<usize>fi2 << 2)) != -1) {
    addStatWawStalls(1);
    return;
  }

  // Allocate functional unit on Thornton's scoreboard
  const qj = (fj >= 0) ? load<i32>(resultUnitPtr + (<usize>fj << 2)) : -1;
  const qk = (fk >= 0) ? load<i32>(resultUnitPtr + (<usize>fk << 2)) : -1;

  const off4: usize = <usize>u << 2;
  store<i32>(unitBusyPtr + off4, 1);
  store<i32>(unitStagePtr + off4, STAGE_READ_WAIT);
  store<i32>(unitOpPtr + off4, fm);
  store<i32>(unitFiPtr + off4, fi);
  store<i32>(unitFi2Ptr + off4, fi2);
  store<i32>(unitFjPtr + off4, fj);
  store<i32>(unitFkPtr + off4, fk);
  store<i32>(unitQjPtr + off4, qj);
  store<i32>(unitQkPtr + off4, qk);
  store<i32>(unitRjPtr + off4, qj == -1 ? 1 : 0);
  store<i32>(unitRkPtr + off4, qk == -1 ? 1 : 0);
  store<i32>(unitImmPtr + off4, imm);
  store<i32>(unitPcPtr + off4, pc);
  store<i32>(unitAuxPtr + off4, aux);

  if (fi >= 0) {
    store<i32>(resultUnitPtr + (<usize>fi << 2), u);
  }
  if (fi2 >= 0) {
    store<i32>(resultUnitPtr + (<usize>fi2 << 2), u);
  }

  if (u == UNIT_BRANCH) {
    setBranchPending(true);
  }
  setCpuPc(pc + 1);
  addStatIssued(1);
}

function anyUnitBusy(): bool {
  for (let u: i32 = 0; u < UNIT_COUNT; u++) {
    if (load<i32>(unitBusyPtr + (<usize>u << 2)) != 0) return true;
  }
  return false;
}

export function runCoreUntilHalt(maxCycles: i32): void {
  for (let c: i32 = 0; c < maxCycles; c++) {
    stageWriteResult();
    stageExec();
    stageReadOperands();
    stageIssue();

    if (anyPpuActive()) {
      stepBarrelRing(2);
    }

    let execCnt: i32 = 0;
    let stallCnt: i32 = 0;
    for (let u: i32 = 0; u < UNIT_COUNT; u++) {
      const off4: usize = <usize>u << 2;
      if (load<i32>(unitBusyPtr + off4) != 0) {
        const st = load<i32>(unitStagePtr + off4);
        if (st == STAGE_EXEC) execCnt++;
        else stallCnt++;
      }
    }
    addStatSimdScore(simdComputeCycleActivityScore(execCnt, stallCnt));
    addStatCycles(1);

    if (cpuHalted && !anyUnitBusy() && !anyPpuActive()) {
      break;
    }
  }
}
