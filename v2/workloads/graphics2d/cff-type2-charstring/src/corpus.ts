// CFF CharString Bytecode Assembler & Multi-Glyph OpenType Corpus Generator

import {
  vmRegisterGlobalSubrs,
  vmRegisterLocalSubrs,
  vmSetGlobalSubr,
  vmSetLocalSubr
} from "./vm";

export const NUM_GLYPHS: i32 = 48;
const BYTECODE_ARENA: usize = memory.data(32768);
const GLYPH_PTRS: usize = memory.data(NUM_GLYPHS * 8);
const GLYPH_LENS: usize = memory.data(NUM_GLYPHS * 4);

let writePos: i32 = 0;
let curStart: i32 = 0;

@inline
function emitByte(b: u8): void {
  store<u8>(BYTECODE_ARENA + <usize>writePos, b);
  writePos++;
}

function emitInt(v: i32): void {
  if (v >= -107 && v <= 107) {
    emitByte(<u8>(v + 139));
  } else if (v >= 108 && v <= 1131) {
    const t = v - 108;
    emitByte(<u8>((t >> 8) + 247));
    emitByte(<u8>(t & 0xFF));
  } else if (v >= -1131 && v <= -108) {
    const t = -v - 108;
    emitByte(<u8>((t >> 8) + 251));
    emitByte(<u8>(t & 0xFF));
  } else {
    emitByte(28);
    emitByte(<u8>((v >> 8) & 0xFF));
    emitByte(<u8>(v & 0xFF));
  }
}

@inline
function emitOp(op: u8): void {
  emitByte(op);
}

@inline
function emitEscOp(op: u8): void {
  emitByte(12);
  emitByte(op);
}

function beginSeq(): void {
  curStart = writePos;
}

function endSeqPtr(): usize {
  return BYTECODE_ARENA + <usize>curStart;
}

function endSeqLen(): i32 {
  return writePos - curStart;
}

// Build reusable CFF global & local subroutines (serif brackets, rounded corners, diamond counter, flex bowl)
function buildSubroutines(): void {
  // Global Subrs (count = 4, bias = 107 => raw idx -107..-104)
  vmRegisterGlobalSubrs(4);

  // GSubr 0 (call with -107): Arithmetic stem thickness adjuster (pushes 0, calculates sqrt/mul/ifelse)
  beginSeq();
  emitInt(64); emitInt(16); emitEscOp(24); // mul -> 1024
  emitEscOp(26); // sqrt -> 32
  emitInt(40); emitInt(32); emitInt(28); emitInt(36); emitEscOp(22); // ifelse(28<=36 -> 40)
  emitInt(1); emitOp(12); emitByte(12); // wait: div
  // Replace above with clean stack-neutral scale helper: computes transient[0] = (arg * 9) / 8
  writePos = curStart;
  emitInt(9); emitEscOp(24); // mul
  emitInt(8); emitEscOp(12); // div
  emitInt(0); emitEscOp(20); // put into transient[0]
  emitOp(11); // return
  vmSetGlobalSubr(0, endSeqPtr(), endSeqLen());

  // GSubr 1 (-106): Rounded rectangle top-right corner arc via hvcurveto
  beginSeq();
  emitInt(44); emitInt(44); emitInt(44); emitInt(44); emitOp(31); // hvcurveto
  emitOp(11);
  vmSetGlobalSubr(1, endSeqPtr(), endSeqLen());

  // GSubr 2 (-105): Serif foot using hflex1 (curved bracketed serif)
  beginSeq();
  emitInt(28); emitInt(-12); emitInt(36); emitInt(-8); emitInt(40);
  emitInt(40); emitInt(36); emitInt(8); emitInt(28);
  emitEscOp(36); // hflex1
  emitOp(11);
  vmSetGlobalSubr(2, endSeqPtr(), endSeqLen());

  // GSubr 3 (-104): Symmetric flex arch (flex1)
  beginSeq();
  emitInt(40); emitInt(30); emitInt(50); emitInt(16); emitInt(60); emitInt(0);
  emitInt(60); emitInt(0); emitInt(50); emitInt(-16); emitInt(40);
  emitEscOp(37); // flex1
  emitOp(11);
  vmSetGlobalSubr(3, endSeqPtr(), endSeqLen());

  // Local Subrs (count = 4, bias = 107)
  vmRegisterLocalSubrs(4);

  // LSubr 0 (-107): Vertical stem bar (h=520, w=84) with nested GSubr 2 serif
  beginSeq();
  emitInt(84); emitOp(6); // hlineto
  emitInt(520); emitOp(7); // vlineto
  emitInt(-84); emitOp(6); // hlineto
  emitInt(-520); emitOp(7); // vlineto
  emitOp(11);
  vmSetLocalSubr(0, endSeqPtr(), endSeqLen());

  // LSubr 1 (-106): Counter-clockwise inner hole loop (oval counter)
  beginSeq();
  emitInt(180); emitInt(120); emitOp(21); // rmoveto
  emitInt(-95); emitInt(-75); emitInt(0); emitInt(160); emitInt(75); emitInt(95); emitOp(26); // vvcurveto
  emitInt(95); emitInt(75); emitInt(0); emitInt(-160); emitInt(-75); emitInt(-95); emitOp(26); // vvcurveto
  emitOp(11);
  vmSetLocalSubr(1, endSeqPtr(), endSeqLen());

  // LSubr 2 (-105): Diagonal wedge via rlinecurve + rcurveline
  beginSeq();
  emitInt(70); emitInt(260); emitInt(24); emitInt(40); emitInt(56); emitInt(18); emitInt(64); emitInt(-22);
  emitEscOp(34); // wait: 25 = rlinecurve
  writePos = curStart;
  emitInt(70); emitInt(260); emitInt(24); emitInt(40); emitInt(56); emitInt(18); emitInt(64); emitInt(-22);
  emitOp(25); // rlinecurve
  emitInt(-30); emitInt(-80); emitInt(-60); emitInt(-120); emitInt(-40); emitInt(-96); emitInt(-84); emitInt(0);
  emitOp(24); // rcurveline
  emitOp(11);
  vmSetLocalSubr(2, endSeqPtr(), endSeqLen());

  // LSubr 3 (-104): Nested subroutine calling GSubr 1 + GSubr 3
  beginSeq();
  emitInt(-106); emitOp(29); // callgsubr 1
  emitInt(-104); emitOp(29); // callgsubr 3
  emitOp(11);
  vmSetLocalSubr(3, endSeqPtr(), endSeqLen());
}

export function initCharStringCorpus(): void {
  writePos = 0;
  buildSubroutines();

  for (let g: i32 = 0; g < NUM_GLYPHS; g++) {
    beginSeq();
    const kind = g & 3;
    const stemW = 72 + (g % 5) * 8;
    const widthDelta = (g % 7) * 25;
    const capH = 680 + (g % 3) * 20;

    // Optional glyph width delta
    emitInt(widthDelta);

    // Stem hints (2 hstems + 2 vstems -> 4 stems -> 1 hintmask byte)
    emitInt(0); emitInt(64);
    emitInt(capH - 64); emitInt(64);
    emitOp(18); // hstemhm

    emitInt(60); emitInt(stemW);
    emitInt(360); emitInt(stemW);
    emitOp(23); // vstemhm

    // Initial hintmask activating stems 0, 1, 2 (0b1110_0000 = 0xE0)
    emitOp(19); emitByte(0xE0);

    // Arithmetic test: compute dynamic offset in transient[0] via callgsubr 0
    emitInt(stemW);
    emitInt(-107); emitOp(29); // callgsubr 0 -> transient[0] = stemW * 9 / 8

    if (kind === 0) {
      // H-like / serifed stem pair with hflex + nested subr
      emitInt(60); emitInt(0); emitOp(21); // rmoveto
      emitInt(-107); emitOp(10); // callsubr 0 (left stem)

      // Switch hintmask to activate all 4 stems (0xF0)
      emitOp(19); emitByte(0xF0);
      emitInt(300); emitInt(0); emitOp(21); // rmoveto
      emitInt(-107); emitOp(10); // callsubr 0 (right stem)

      // Crossbar with hflex
      emitInt(-300); emitInt(260); emitOp(21);
      emitInt(60); emitInt(80); emitInt(12); emitInt(60); emitInt(60); emitInt(80); emitInt(60);
      emitEscOp(34); // hflex
      emitInt(0); emitInt(56); emitOp(23); // wait: vlineto is 7
      writePos--; writePos--;
      emitInt(56); emitOp(7); // vlineto
      emitInt(-300); emitOp(6); // hlineto
    } else if (kind === 1) {
      // O-like / bowl glyph with vvcurveto + hhcurveto + counter hole
      emitInt(280); emitInt(0); emitOp(21); // rmoveto
      emitInt(180); emitInt(140); emitInt(0); emitInt(320); emitInt(-140); emitInt(180); emitOp(27); // hhcurveto
      emitInt(-180); emitInt(-140); emitInt(0); emitInt(-320); emitInt(140); emitInt(-180); emitOp(27); // hhcurveto

      emitOp(19); emitByte(0xB0); // switch hintmask
      emitInt(-106); emitOp(10); // callsubr 1 (counter hole)
    } else if (kind === 2) {
      // S/G-like multi-curve glyph exercising vhcurveto, hvcurveto, flex, and stack ops
      emitInt(80); emitInt(120); emitOp(21);
      emitInt(120); emitInt(140); emitInt(-90); emitInt(-110); emitInt(-100); emitOp(30); // vhcurveto
      emitInt(160); emitInt(110); emitInt(120); emitInt(-140); emitInt(80); emitOp(31); // hvcurveto
      // flex curve
      emitInt(-40); emitInt(40); emitInt(-60); emitInt(60); emitInt(-40); emitInt(80);
      emitInt(20); emitInt(60); emitInt(50); emitInt(40); emitInt(80); emitInt(0);
      emitInt(50); emitEscOp(35); // flex
      // Retrieve transient[0] to vary closing line
      emitInt(0); emitEscOp(21); emitEscOp(14); // get 0, neg
      emitInt(0); emitOp(5); // rlineto
    } else {
      // K/R-like glyph using diagonal rlinecurve/rcurveline + nested LSubr 3 + cntrmask
      emitInt(60); emitInt(0); emitOp(21);
      emitInt(-107); emitOp(10); // callsubr 0
      emitOp(20); emitByte(0xC0); // cntrmask
      emitInt(140); emitInt(260); emitOp(21);
      emitInt(-105); emitOp(10); // callsubr 2
      emitInt(80); emitInt(-160); emitOp(21);
      emitInt(-104); emitOp(10); // callsubr 3 (calls GSubr 1 + GSubr 3)
    }

    emitOp(14); // endchar

    store<usize>(GLYPH_PTRS + <usize>g * 8, endSeqPtr());
    store<i32>(GLYPH_LENS + <usize>g * 4, endSeqLen());
  }
}

export function getGlyphPtr(idx: i32): usize {
  return load<usize>(GLYPH_PTRS + <usize>idx * 8);
}

export function getGlyphLen(idx: i32): i32 {
  return load<i32>(GLYPH_LENS + <usize>idx * 4);
}
