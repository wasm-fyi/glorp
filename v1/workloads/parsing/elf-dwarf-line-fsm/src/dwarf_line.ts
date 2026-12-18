import {
  curGetPos,
  curReadI8,
  curReadSLEB128,
  curReadU16,
  curReadU32,
  curReadU64,
  curReadU8,
  curReadULEB128,
  curReset,
  curSetLimit,
  curSetPos,
  curSkipCString,
  dwarfBufPtr,
} from "./leb128";

// DWARF Standard Line Opcodes
export const DW_LNS_copy: u8 = 1;
export const DW_LNS_advance_pc: u8 = 2;
export const DW_LNS_advance_line: u8 = 3;
export const DW_LNS_set_file: u8 = 4;
export const DW_LNS_set_column: u8 = 5;
export const DW_LNS_negate_stmt: u8 = 6;
export const DW_LNS_set_basic_block: u8 = 7;
export const DW_LNS_const_add_pc: u8 = 8;
export const DW_LNS_fixed_advance_pc: u8 = 9;
export const DW_LNS_set_prologue_end: u8 = 10;
export const DW_LNS_set_epilogue_begin: u8 = 11;
export const DW_LNS_set_isa: u8 = 12;

// DWARF Extended Line Opcodes
export const DW_LNE_end_sequence: u8 = 1;
export const DW_LNE_set_address: u8 = 2;
export const DW_LNE_define_file: u8 = 3;
export const DW_LNE_set_discriminator: u8 = 4;

export const MAX_ROWS: i32 = 256;
const rowTablePtr: usize = memory.data(256 * 24);
const stdOpcodeLenPtr: usize = memory.data(32);

export let gRowCount: i32 = 0;
export let gFileCount: i32 = 0;
export let gDirHash: u32 = 0;

let regAddress: u64 = 0;
let regOpIndex: u32 = 0;
let regFile: u32 = 1;
let regLine: i32 = 1;
let regColumn: u32 = 0;
let regIsStmt: bool = false;
let regBasicBlock: bool = false;
let regEndSequence: bool = false;
let regPrologueEnd: bool = false;
let regEpilogueBegin: bool = false;
let regIsa: u32 = 0;
let regDiscriminator: u32 = 0;

function resetRegisters(defaultIsStmt: bool): void {
  regAddress = 0;
  regOpIndex = 0;
  regFile = 1;
  regLine = 1;
  regColumn = 0;
  regIsStmt = defaultIsStmt;
  regBasicBlock = false;
  regEndSequence = false;
  regPrologueEnd = false;
  regEpilogueBegin = false;
  regIsa = 0;
  regDiscriminator = 0;
}

function emitRow(): void {
  if (gRowCount >= MAX_ROWS) return;
  const p = rowTablePtr + <usize>(gRowCount * 24);
  store<u64>(p, regAddress);
  store<i32>(p + 8, regLine);
  store<u32>(p + 12, regFile);
  store<u32>(p + 16, regColumn);
  const flags: u8 =
    (regIsStmt ? 1 : 0) |
    (regBasicBlock ? 2 : 0) |
    (regEndSequence ? 4 : 0) |
    (regPrologueEnd ? 8 : 0) |
    (regEpilogueBegin ? 16 : 0);
  store<u8>(p + 20, flags);
  store<u8>(p + 21, <u8>(regDiscriminator & 0xFF));
  store<u8>(p + 22, <u8>(regIsa & 0xFF));
  store<u8>(p + 23, <u8>(regOpIndex & 0xFF));
  gRowCount += 1;
}

@inline function advancePc(opAdvance: u32, minInsnLen: u32, maxOpsPerInsn: u32): void {
  const newOp = regOpIndex + opAdvance;
  regAddress += <u64>((newOp / maxOpsPerInsn) * minInsnLen);
  regOpIndex = newOp % maxOpsPerInsn;
}

export function executeDebugLineProgram(totalBytes: i32, addrSize: u8): bool {
  gRowCount = 0;
  gFileCount = 0;
  gDirHash = 0;
  if (totalBytes < 15) return false;

  curReset(0, totalBytes);

  const unitLen = curReadU32();
  const unitEnd = 4 + <i32>unitLen;
  if (unitEnd > totalBytes) return false;
  curSetLimit(unitEnd);

  const version = curReadU16();
  if (version < 2 || version > 4) return false;
  const headerLen = curReadU32();
  const programStart = curGetPos() + <i32>headerLen;
  if (programStart > unitEnd) return false;

  const minInsnLen: u32 = <u32>curReadU8();
  let maxOpsPerInsn: u32 = 1;
  if (version >= 4) {
    maxOpsPerInsn = <u32>curReadU8();
    if (maxOpsPerInsn == 0) return false;
  }
  const defaultIsStmt = curReadU8() != 0;
  const lineBase: i32 = <i32>curReadI8();
  const lineRange: i32 = <i32>curReadU8();
  const opcodeBase: u8 = curReadU8();
  if (lineRange == 0 || opcodeBase == 0) return false;

  for (let i: i32 = 1; i < <i32>opcodeBase; i++) {
    store<u8>(stdOpcodeLenPtr + <usize>i, curReadU8());
  }

  let hDir: u32 = 2166136261;
  while (curGetPos() < programStart) {
    if (load<u8>(dwarfBufPtr + <usize>curGetPos()) == 0) {
      curSetPos(curGetPos() + 1);
      break;
    }
    hDir ^= curSkipCString();
    hDir *= 16777619;
  }

  while (curGetPos() < programStart) {
    if (load<u8>(dwarfBufPtr + <usize>curGetPos()) == 0) {
      curSetPos(curGetPos() + 1);
      break;
    }
    hDir ^= curSkipCString();
    const dirIdx = curReadULEB128();
    const mtime = curReadULEB128();
    const fsize = curReadULEB128();
    hDir = (hDir ^ dirIdx ^ mtime ^ fsize) * 16777619;
    gFileCount += 1;
  }
  gDirHash = hDir;

  curSetPos(programStart);
  resetRegisters(defaultIsStmt);

  while (curGetPos() < unitEnd) {
    const opcode = curReadU8();

    if (opcode == 0) {
      const extLen = curReadULEB128();
      const extEnd = curGetPos() + <i32>extLen;
      if (extEnd > unitEnd || extLen == 0) return false;
      const subOp = curReadU8();

      if (subOp == DW_LNE_end_sequence) {
        regEndSequence = true;
        emitRow();
        resetRegisters(defaultIsStmt);
      } else if (subOp == DW_LNE_set_address) {
        if (addrSize == 8) {
          regAddress = curReadU64();
        } else {
          regAddress = <u64>curReadU32();
        }
        regOpIndex = 0;
      } else if (subOp == DW_LNE_define_file) {
        const fh = curSkipCString();
        const d = curReadULEB128();
        const m = curReadULEB128();
        const sz = curReadULEB128();
        gDirHash = (gDirHash ^ fh ^ d ^ m ^ sz) * 16777619;
        gFileCount += 1;
      } else if (subOp == DW_LNE_set_discriminator) {
        regDiscriminator = curReadULEB128();
      }
      curSetPos(extEnd);
    } else if (opcode < opcodeBase) {
      if (opcode == DW_LNS_copy) {
        emitRow();
        regBasicBlock = false;
        regPrologueEnd = false;
        regEpilogueBegin = false;
        regDiscriminator = 0;
      } else if (opcode == DW_LNS_advance_pc) {
        advancePc(curReadULEB128(), minInsnLen, maxOpsPerInsn);
      } else if (opcode == DW_LNS_advance_line) {
        regLine += curReadSLEB128();
      } else if (opcode == DW_LNS_set_file) {
        regFile = curReadULEB128();
      } else if (opcode == DW_LNS_set_column) {
        regColumn = curReadULEB128();
      } else if (opcode == DW_LNS_negate_stmt) {
        regIsStmt = !regIsStmt;
      } else if (opcode == DW_LNS_set_basic_block) {
        regBasicBlock = true;
      } else if (opcode == DW_LNS_const_add_pc) {
        const adj: u32 = <u32>(255 - <i32>opcodeBase);
        advancePc(adj / <u32>lineRange, minInsnLen, maxOpsPerInsn);
      } else if (opcode == DW_LNS_fixed_advance_pc) {
        regAddress += <u64>curReadU16();
        regOpIndex = 0;
      } else if (opcode == DW_LNS_set_prologue_end) {
        regPrologueEnd = true;
      } else if (opcode == DW_LNS_set_epilogue_begin) {
        regEpilogueBegin = true;
      } else if (opcode == DW_LNS_set_isa) {
        regIsa = curReadULEB128();
      } else {
        const argCnt = <i32>load<u8>(stdOpcodeLenPtr + <usize>opcode);
        for (let a: i32 = 0; a < argCnt; a++) {
          curReadULEB128();
        }
      }
    } else {
      const adjusted: i32 = <i32>opcode - <i32>opcodeBase;
      const opAdv: u32 = <u32>(adjusted / lineRange);
      const lineInc: i32 = lineBase + (adjusted % lineRange);
      advancePc(opAdv, minInsnLen, maxOpsPerInsn);
      regLine += lineInc;
      emitRow();
      regBasicBlock = false;
      regPrologueEnd = false;
      regEpilogueBegin = false;
      regDiscriminator = 0;
    }
  }
  return true;
}

export function rowAddr(idx: i32): u64 {
  return load<u64>(rowTablePtr + <usize>(idx * 24));
}

export function rowLine(idx: i32): i32 {
  return load<i32>(rowTablePtr + <usize>(idx * 24 + 8));
}

export function rowFile(idx: i32): u32 {
  return load<u32>(rowTablePtr + <usize>(idx * 24 + 12));
}

export function rowCol(idx: i32): u32 {
  return load<u32>(rowTablePtr + <usize>(idx * 24 + 16));
}

export function rowFlags(idx: i32): u8 {
  return load<u8>(rowTablePtr + <usize>(idx * 24 + 20));
}

export function rowDisc(idx: i32): u8 {
  return load<u8>(rowTablePtr + <usize>(idx * 24 + 21));
}

export function lookupLineByPC(pc: u64): i32 {
  let lo: i32 = 0;
  let hi: i32 = gRowCount - 1;
  let best: i32 = -1;
  while (lo <= hi) {
    const mid = (lo + hi) >> 1;
    const a = rowAddr(mid);
    if (a <= pc) {
      best = mid;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  if (best < 0 || (rowFlags(best) & 4) != 0) return -1;
  return rowLine(best);
}
