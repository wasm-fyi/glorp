import "./abort";
import {
  wrGetPos,
  wrPatchU32,
  wrPatchU8,
  wrReset,
  wrWriteCString,
  wrWriteSLEB128,
  wrWriteU16,
  wrWriteU32,
  wrWriteU64,
  wrWriteU8,
  wrWriteULEB128,
} from "./leb128";
import {
  DW_LNE_define_file,
  DW_LNE_end_sequence,
  DW_LNE_set_address,
  DW_LNE_set_discriminator,
  DW_LNS_advance_line,
  DW_LNS_advance_pc,
  DW_LNS_const_add_pc,
  DW_LNS_copy,
  DW_LNS_fixed_advance_pc,
  DW_LNS_negate_stmt,
  DW_LNS_set_basic_block,
  DW_LNS_set_column,
  DW_LNS_set_epilogue_begin,
  DW_LNS_set_file,
  DW_LNS_set_isa,
  DW_LNS_set_prologue_end,
  executeDebugLineProgram,
  gDirHash,
  gFileCount,
  gRowCount,
  lookupLineByPC,
  rowAddr,
  rowCol,
  rowDisc,
  rowFile,
  rowFlags,
  rowLine,
} from "./dwarf_line";

function mix64(h: u64, v: u64): u64 {
  const x = (h ^ v) * 1099511628211;
  return x ^ (x >> 31);
}

function emitSpecial(lineDelta: i32, pcDelta: u32, lineBase: i32, lineRange: i32, opcodeBase: u8): void {
  const op = <u8>(<i32>opcodeBase + (lineDelta - lineBase) + <i32>pcDelta * lineRange);
  wrWriteU8(op);
}

function emitExt(subOp: u8, payloadLen: u32): void {
  wrWriteU8(0);
  wrWriteULEB128(1 + payloadLen);
  wrWriteU8(subOp);
}

function buildX64Program(): i32 {
  wrReset();
  wrWriteU32(0);
  wrWriteU16(4);
  const hdrLenPos = wrGetPos();
  wrWriteU32(0);
  const hdrStart = wrGetPos();

  wrWriteU8(1);
  wrWriteU8(1);
  wrWriteU8(1);
  wrWriteU8(<u8>(<i8>-5));
  wrWriteU8(14);
  wrWriteU8(13);

  const stdLens: StaticArray<u8> = [0, 1, 1, 1, 1, 0, 0, 0, 1, 0, 0, 1];
  for (let i: i32 = 0; i < 12; i++) {
    wrWriteU8(stdLens[i]);
  }

  wrWriteCString("src");
  wrWriteCString("include");
  wrWriteU8(0);

  wrWriteCString("main.c");
  wrWriteULEB128(1); wrWriteULEB128(0); wrWriteULEB128(1024);
  wrWriteCString("parser.c");
  wrWriteULEB128(1); wrWriteULEB128(0); wrWriteULEB128(4096);
  wrWriteU8(0);

  const progStart = wrGetPos();
  wrPatchU32(hdrLenPos, <u32>(progStart - hdrStart));

  emitExt(DW_LNE_set_address, 8);
  wrWriteU64(0x401000);
  wrWriteU8(DW_LNS_advance_line);
  wrWriteSLEB128(9);
  wrWriteU8(DW_LNS_set_column);
  wrWriteULEB128(5);
  wrWriteU8(DW_LNS_set_prologue_end);
  wrWriteU8(DW_LNS_copy);

  emitSpecial(2, 4, -5, 14, 13);
  wrWriteU8(DW_LNS_set_file);
  wrWriteULEB128(2);
  wrWriteU8(DW_LNS_set_column);
  wrWriteULEB128(12);
  emitExt(DW_LNE_set_discriminator, 1);
  wrWriteULEB128(3);
  wrWriteU8(DW_LNS_negate_stmt);
  emitSpecial(5, 6, -5, 14, 13);

  wrWriteU8(DW_LNS_set_file);
  wrWriteULEB128(1);
  wrWriteU8(DW_LNS_negate_stmt);
  wrWriteU8(DW_LNS_advance_line);
  wrWriteSLEB128(-6);
  wrWriteU8(DW_LNS_const_add_pc);
  wrWriteU8(DW_LNS_set_basic_block);
  wrWriteU8(DW_LNS_set_epilogue_begin);
  wrWriteU8(DW_LNS_copy);

  wrWriteU8(DW_LNS_fixed_advance_pc);
  wrWriteU16(9);
  emitExt(DW_LNE_end_sequence, 0);

  // Dynamically compute DW_LNE_define_file extended opcode length
  wrWriteU8(0);
  const lenPos = wrGetPos();
  wrWriteU8(0); // 1-byte ULEB128 placeholder
  const extStart = wrGetPos();
  wrWriteU8(DW_LNE_define_file);
  wrWriteCString("util.c");
  wrWriteULEB128(2); wrWriteULEB128(1700000000); wrWriteULEB128(512);
  wrPatchU8(lenPos, <u8>(wrGetPos() - extStart));

  emitExt(DW_LNE_set_address, 8);
  wrWriteU64(0x402000);
  wrWriteU8(DW_LNS_set_file);
  wrWriteULEB128(3);
  wrWriteU8(DW_LNS_advance_line);
  wrWriteSLEB128(41);
  wrWriteU8(DW_LNS_set_isa);
  wrWriteULEB128(1);
  wrWriteU8(DW_LNS_copy);

  emitSpecial(1, 8, -5, 14, 13);
  wrWriteU8(DW_LNS_advance_pc);
  wrWriteULEB128(16);
  emitExt(DW_LNE_end_sequence, 0);

  wrPatchU32(0, <u32>(wrGetPos() - 4));
  return wrGetPos();
}

function buildArm64Program(): i32 {
  wrReset();
  wrWriteU32(0);
  wrWriteU16(4);
  const hdrLenPos = wrGetPos();
  wrWriteU32(0);
  const hdrStart = wrGetPos();

  wrWriteU8(4);
  wrWriteU8(1);
  wrWriteU8(1);
  wrWriteU8(<u8>(<i8>-5));
  wrWriteU8(14);
  wrWriteU8(13);
  const stdLens: StaticArray<u8> = [0, 1, 1, 1, 1, 0, 0, 0, 1, 0, 0, 1];
  for (let i: i32 = 0; i < 12; i++) wrWriteU8(stdLens[i]);

  wrWriteCString("arch/arm64");
  wrWriteU8(0);
  wrWriteCString("entry.S");
  wrWriteULEB128(1); wrWriteULEB128(0); wrWriteULEB128(2048);
  wrWriteU8(0);

  wrPatchU32(hdrLenPos, <u32>(wrGetPos() - hdrStart));

  emitExt(DW_LNE_set_address, 4);
  wrWriteU32(0x80000);
  wrWriteU8(DW_LNS_advance_line);
  wrWriteSLEB128(99);
  wrWriteU8(DW_LNS_copy);

  for (let k: i32 = 0; k < 20; k++) {
    emitSpecial((k % 3) + 1, 2, -5, 14, 13);
  }
  wrWriteU8(DW_LNS_advance_pc);
  wrWriteULEB128(4);
  emitExt(DW_LNE_end_sequence, 0);

  wrPatchU32(0, <u32>(wrGetPos() - 4));
  return wrGetPos();
}

export function benchmark(): u64 {
  let h: u64 = 14695981039346656037;

  const len1 = buildX64Program();
  if (!executeDebugLineProgram(len1, 8)) return 0xDEAD0001;
  if (gRowCount != 8 || gFileCount != 3) return 0xDEAD0002;
  if (lookupLineByPC(0x401000) != 10) return 0xDEAD0003;
  if (lookupLineByPC(0x401005) != 12) return 0xDEAD0004;
  if (lookupLineByPC(0x40100A) != 17) return 0xDEAD0005;
  if (lookupLineByPC(0x40101B) != 11) return 0xDEAD0006;
  if (lookupLineByPC(0x401024) != -1) return 0xDEAD0007;
  if (lookupLineByPC(0x402000) != 42) return 0xDEAD0008;
  if (lookupLineByPC(0x402008) != 43) return 0xDEAD0009;

  h = mix64(h, <u64>gDirHash ^ <u64>gRowCount);
  for (let i: i32 = 0; i < gRowCount; i++) {
    h = mix64(h, rowAddr(i));
    h = mix64(h, (<u64>rowLine(i) << 32) | (<u64>rowFile(i) << 16) | <u64>rowCol(i));
    h = mix64(h, (<u64>rowFlags(i) << 8) | <u64>rowDisc(i));
  }

  const len2 = buildArm64Program();
  if (!executeDebugLineProgram(len2, 4)) return 0xDEAD0010;
  if (gRowCount != 22) return 0xDEAD0011;
  if (lookupLineByPC(0x80000) != 100) return 0xDEAD0012;

  h = mix64(h, <u64>gDirHash ^ <u64>gRowCount);
  for (let i: i32 = 0; i < gRowCount; i++) {
    h = mix64(h, rowAddr(i));
    h = mix64(h, (<u64>rowLine(i) << 16) | <u64>rowFlags(i));
  }

  return h;
}
