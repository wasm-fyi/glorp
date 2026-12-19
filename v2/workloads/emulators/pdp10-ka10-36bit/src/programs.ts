// PDP-10 KA10 instruction encoder and realistic multi-workload program suite.

import { Ka10Cpu } from "./ka10";
import { MASK36, packHalves } from "./word36";

@inline
export function insn(op: u32, ac: u32, idx: u32, y: u32, indirect: bool = false): u64 {
  return (
    ((<u64>(op & 0x1FF)) << 27) |
    ((<u64>(ac & 0xF)) << 23) |
    (indirect ? (<u64>1 << 22) : 0) |
    ((<u64>(idx & 0xF)) << 18) |
    (<u64>(y & 0x3FFFF))
  );
}

@inline
export function bytePtr(pos: u32, size: u32, idx: u32, y: u32, indirect: bool = false): u64 {
  return (
    ((<u64>(pos & 0x3F)) << 30) |
    ((<u64>(size & 0x3F)) << 24) |
    (indirect ? (<u64>1 << 22) : 0) |
    ((<u64>(idx & 0xF)) << 18) |
    (<u64>(y & 0x3FFFF))
  );
}

// Program 1: Variable-width byte-pointer text transcoding & 6-bit SIXBIT packer (7-bit ASCII -> 6-bit SIXBIT + 9-bit CRC)
export function loadBytePointerTranscoder(cpu: Ka10Cpu): void {
  cpu.reset();
  // Source packed 7-bit ASCII words at 0o1000..0o1027 (5 chars per 36-bit word -> 120 chars)
  const srcBase: u32 = 0o1000;
  const dstBase: u32 = 0o1200;
  const bpSrcAddr: u32 = 0o40;
  const bpDstAddr: u32 = 0o41;
  const bpMetaAddr: u32 = 0o42;
  const charCount: u32 = 120;

  let seed: u32 = 0x5A3C961F;
  for (let w: u32 = 0; w < 24; w++) {
    let word: u64 = 0;
    for (let c: i32 = 0; c < 5; c++) {
      seed = seed * 1664525 + 1013904223;
      const ch = 0x41 + ((seed >>> 16) % 26); // 'A'..'Z'
      // First 7-bit char sits at bits 35..29 (pos=29), next at 22, 15, 8, 1
      const pos = 29 - c * 7;
      word |= (<u64>ch) << pos;
    }
    cpu.writeMem(srcBase + w, word);
  }

  // Initial byte pointers: P=36, S=7 for ILDB; P=36, S=6 for IDPB; P=36, S=9 for 9-bit digest
  cpu.writeMem(bpSrcAddr, bytePtr(36, 7, 0, srcBase));
  cpu.writeMem(bpDstAddr, bytePtr(36, 6, 0, dstBase));
  cpu.writeMem(bpMetaAddr, bytePtr(36, 9, 0, 0o1400));

  // AC1 = loop counter (-120 in left/right, or count down via SOJG)
  // AC2 = extracted byte, AC3 = running 36-bit rolling hash, AC4 = histogram xor
  let pc: u32 = 0o100;
  cpu.writeMem(pc++, insn(0o201, 1, 0, charCount));     // MOVEI 1, 120
  cpu.writeMem(pc++, insn(0o401, 3, 0, 0));             // SETZI 3, 0
  cpu.writeMem(pc++, insn(0o401, 4, 0, 0));             // SETZI 4, 0
  const loopPc = pc;
  cpu.writeMem(pc++, insn(0o134, 2, 0, bpSrcAddr));     // ILDB 2, bpSrcAddr (7-bit ASCII)
  cpu.writeMem(pc++, insn(0o275, 2, 0, 0o40));          // SUBI 2, 040 (convert ASCII -> SIXBIT)
  cpu.writeMem(pc++, insn(0o136, 2, 0, bpDstAddr));     // IDPB 2, bpDstAddr (pack 6 per word)
  cpu.writeMem(pc++, insn(0o270, 3, 0, 2));             // ADD 3, 2
  cpu.writeMem(pc++, insn(0o241, 3, 0, 5));             // ROT 3, 5
  cpu.writeMem(pc++, insn(0o430, 3, 0, 2));             // XOR 3, 2
  cpu.writeMem(pc++, insn(0o221, 2, 0, 17));            // IMULI 2, 17
  cpu.writeMem(pc++, insn(0o136, 2, 0, bpMetaAddr));    // IDPB 2, bpMetaAddr (9-bit slice)
  cpu.writeMem(pc++, insn(0o430, 4, 0, 3));             // XOR 4, 3
  cpu.writeMem(pc++, insn(0o367, 1, 0, loopPc));        // SOJG 1, loopPc
  cpu.writeMem(pc++, insn(0o202, 3, 0, 0o50));          // MOVEM 3, 0o50
  cpu.writeMem(pc++, insn(0o202, 4, 0, 0o51));          // MOVEM 4, 0o51
  cpu.writeMem(pc++, insn(0o254, 4, 0, pc));            // HALT (JRST 4, .)
  cpu.pc = 0o100;
}

// Program 2: Recursive PUSHJ/POPJ Merge-Insertion / Quicksort & Stack-frame Fibonacci + BLT copy
export function loadRecursivePushjProgram(cpu: Ka10Cpu): void {
  cpu.reset();
  const arrBase: u32 = 0o2000;
  const arrCopy: u32 = 0o2200;
  const arrLen: u32 = 48;

  // Populate 48 signed 36-bit integers (mix of positive and negative 36-bit two's complement)
  let s: u64 = 0x123456789;
  for (let i: u32 = 0; i < arrLen; i++) {
    s = (s * 6364136223846793005 + 1442695040888963407) & MASK36;
    cpu.writeMem(arrBase + i, s);
  }

  // Stack pointer in AC 17 (octal 0o17 == 15): -512 ,, 0o3000
  cpu.writeAc(15, packHalves((0x40000 - 512) & 0x3FFFF, 0o3000));

  // Subroutine addresses:
  const subFib: u32 = 0o300;
  const subSort: u32 = 0o340;
  const subSum: u32 = 0o420;

  // Main at 0o100:
  let pc: u32 = 0o100;
  // 1) BLT copy arrBase..arrBase+47 -> arrCopy..arrCopy+47
  cpu.writeMem(pc++, insn(0o205, 1, 0, arrBase));               // MOVSI 1, arrBase
  cpu.writeMem(pc++, insn(0o541, 1, 0, arrCopy));               // HRRI 1, arrCopy
  cpu.writeMem(pc++, insn(0o251, 1, 0, arrCopy + arrLen - 1));  // BLT 1, arrCopy+47

  // 2) Call recursive fib(14) via PUSHJ 15, subFib
  cpu.writeMem(pc++, insn(0o201, 1, 0, 14));                    // MOVEI 1, 14
  cpu.writeMem(pc++, insn(0o260, 15, 0, subFib));               // PUSHJ 15, subFib
  cpu.writeMem(pc++, insn(0o202, 2, 0, 0o60));                  // MOVEM 2, 0o60 (fib result)

  // 3) Sort arrCopy[0..47] via PUSHJ 15, subSort
  cpu.writeMem(pc++, insn(0o201, 1, 0, arrCopy));               // MOVEI 1, arrCopy
  cpu.writeMem(pc++, insn(0o201, 2, 0, arrLen));                // MOVEI 2, arrLen
  cpu.writeMem(pc++, insn(0o260, 15, 0, subSort));              // PUSHJ 15, subSort

  // 4) Compute 72-bit weighted sum via PUSHJ 15, subSum
  cpu.writeMem(pc++, insn(0o201, 1, 0, arrCopy));               // MOVEI 1, arrCopy
  cpu.writeMem(pc++, insn(0o201, 2, 0, arrLen));                // MOVEI 2, arrLen
  cpu.writeMem(pc++, insn(0o260, 15, 0, subSum));               // PUSHJ 15, subSum
  cpu.writeMem(pc++, insn(0o202, 3, 0, 0o61));                  // MOVEM 3, 0o61
  cpu.writeMem(pc++, insn(0o202, 4, 0, 0o62));                  // MOVEM 4, 0o62
  cpu.writeMem(pc++, insn(0o254, 4, 0, pc));                    // HALT

  // subFib(n in AC1) -> result in AC2 (recursive PUSH/POP/PUSHJ/POPJ)
  pc = subFib;
  cpu.writeMem(pc++, insn(0o307, 1, 0, 1));                     // CAIG 1, 1 (skip if AC1 > 1)
  cpu.writeMem(pc++, insn(0o254, 0, 0, subFib + 13));           // JRST baseCase
  cpu.writeMem(pc++, insn(0o261, 15, 0, 1));                    // PUSH 15, 1 (save n)
  cpu.writeMem(pc++, insn(0o275, 1, 0, 1));                     // SUBI 1, 1
  cpu.writeMem(pc++, insn(0o260, 15, 0, subFib));               // PUSHJ 15, subFib
  cpu.writeMem(pc++, insn(0o262, 15, 0, 1));                    // POP 15, 1 (restore n)
  cpu.writeMem(pc++, insn(0o261, 15, 0, 2));                    // PUSH 15, 2 (save fib(n-1))
  cpu.writeMem(pc++, insn(0o275, 1, 0, 2));                     // SUBI 1, 2
  cpu.writeMem(pc++, insn(0o260, 15, 0, subFib));               // PUSHJ 15, subFib
  cpu.writeMem(pc++, insn(0o262, 15, 0, 3));                    // POP 15, 3 (fib(n-1))
  cpu.writeMem(pc++, insn(0o270, 2, 0, 3));                     // ADD 2, 3
  cpu.writeMem(pc++, insn(0o263, 15, 0, 0));                    // POPJ 15,
  cpu.writeMem(pc++, insn(0o254, 0, 0, subFib + 11));           // pad
  // baseCase at subFib + 13:
  cpu.writeMem(pc++, insn(0o200, 2, 0, 1));                     // MOVE 2, 1
  cpu.writeMem(pc++, insn(0o263, 15, 0, 0));                    // POPJ 15,

  // subSort(base in AC1, len in AC2): Comb/Bubble pass using CAMG signed 36-bit compare + EXCH
  pc = subSort;
  cpu.writeMem(pc++, insn(0o200, 3, 0, 2));                     // MOVE 3, 2 (outer i = len)
  const outerLoop = pc;
  cpu.writeMem(pc++, insn(0o363, 3, 0, subSort + 13));          // SOJLE 3, done
  cpu.writeMem(pc++, insn(0o200, 4, 0, 1));                     // MOVE 4, 1 (ptr = base)
  cpu.writeMem(pc++, insn(0o200, 5, 0, 3));                     // MOVE 5, 3 (inner j = i)
  const innerLoop = pc;
  cpu.writeMem(pc++, insn(0o200, 6, 4, 0));                     // MOVE 6, 0(4)
  cpu.writeMem(pc++, insn(0o317, 6, 4, 1));                     // CAMG 6, 1(4) (skip if a[j] > a[j+1])
  cpu.writeMem(pc++, insn(0o254, 0, 0, innerLoop + 4));         // JRST noSwap
  cpu.writeMem(pc++, insn(0o250, 6, 4, 1));                     // EXCH 6, 1(4)
  cpu.writeMem(pc++, insn(0o202, 6, 4, 0));                     // MOVEM 6, 0(4)
  // noSwap at innerLoop + 4:
  cpu.writeMem(pc++, insn(0o271, 4, 0, 1));                     // ADDI 4, 1
  cpu.writeMem(pc++, insn(0o367, 5, 0, innerLoop));             // SOJG 5, innerLoop
  cpu.writeMem(pc++, insn(0o254, 0, 0, outerLoop));             // JRST outerLoop
  cpu.writeMem(pc++, insn(0o254, 0, 0, outerLoop));             // pad
  // done at subSort + 13:
  cpu.writeMem(pc++, insn(0o263, 15, 0, 0));                    // POPJ 15,

  // subSum(base in AC1, len in AC2) -> 36-bit hash in AC3, leading-zero stats in AC4
  pc = subSum;
  cpu.writeMem(pc++, insn(0o401, 3, 0, 0));                     // SETZI 3, 0
  cpu.writeMem(pc++, insn(0o401, 4, 0, 0));                     // SETZI 4, 0
  const sumLoop = pc;
  cpu.writeMem(pc++, insn(0o200, 5, 1, 0));                     // MOVE 5, 0(1)
  cpu.writeMem(pc++, insn(0o221, 5, 0, 31));                    // IMULI 5, 31
  cpu.writeMem(pc++, insn(0o270, 3, 0, 5));                     // ADD 3, 5
  cpu.writeMem(pc++, insn(0o240, 5, 0, 0o377775));              // ASH 5, -3
  cpu.writeMem(pc++, insn(0o430, 4, 0, 5));                     // XOR 4, 5
  cpu.writeMem(pc++, insn(0o271, 1, 0, 1));                     // ADDI 1, 1
  cpu.writeMem(pc++, insn(0o367, 2, 0, sumLoop));               // SOJG 2, sumLoop
  cpu.writeMem(pc++, insn(0o263, 15, 0, 0));                    // POPJ 15,

  cpu.pc = 0o100;
}

// Program 3: Halfword dispatch table + 72-bit MUL/IDIV + JFFO + XCT
export function loadHalfwordAndAluProgram(cpu: Ka10Cpu): void {
  cpu.reset();
  // Dispatch table of 4 instructions at 0o500..0o503 executed via XCT @table(idx)
  cpu.writeMem(0o500, insn(0o554, 6, 0, 5));  // HLRZ 6, 5
  cpu.writeMem(0o501, insn(0o550, 6, 0, 5));  // HRRZ 6, 5
  cpu.writeMem(0o502, insn(0o574, 6, 0, 5));  // HLRE 6, 5
  cpu.writeMem(0o503, insn(0o570, 6, 0, 5));  // HRRE 6, 5

  let pc: u32 = 0o100;
  cpu.writeMem(pc++, insn(0o201, 1, 0, 64));            // MOVEI 1, 64
  cpu.writeMem(pc++, insn(0o205, 5, 0, 0o523417));      // MOVSI 5, 0523417
  cpu.writeMem(pc++, insn(0o541, 5, 0, 0o641235));      // HRRI 5, 0641235
  cpu.writeMem(pc++, insn(0o401, 8, 0, 0));             // SETZI 8, 0 (accumulator)
  const loopPc = pc;
  cpu.writeMem(pc++, insn(0o200, 7, 0, 1));             // MOVE 7, 1
  cpu.writeMem(pc++, insn(0o405, 7, 0, 3));             // ANDI 7, 3 (table idx)
  cpu.writeMem(pc++, insn(0o256, 0, 7, 0o500));         // XCT 0o500(7)
  cpu.writeMem(pc++, insn(0o224, 6, 0, 5));             // MUL 6, 5 (72-bit in AC6, AC7)
  cpu.writeMem(pc++, insn(0o430, 8, 0, 6));             // XOR 8, 6
  cpu.writeMem(pc++, insn(0o270, 8, 0, 7));             // ADD 8, 7
  cpu.writeMem(pc++, insn(0o231, 5, 0, 17));            // IDIVI 5, 17 (quotient AC5, rem AC6)
  cpu.writeMem(pc++, insn(0o270, 5, 0, 6));             // ADD 5, 6
  cpu.writeMem(pc++, insn(0o242, 5, 0, 7));             // LSH 5, 7
  cpu.writeMem(pc++, insn(0o430, 5, 0, 8));             // XOR 5, 8
  cpu.writeMem(pc++, insn(0o243, 5, 0, pc + 2));        // JFFO 5, +2 (AC6 gets leading zeros)
  cpu.writeMem(pc++, insn(0o271, 6, 0, 1));             // ADDI 6, 1
  cpu.writeMem(pc++, insn(0o270, 8, 0, 6));             // ADD 8, 6
  cpu.writeMem(pc++, insn(0o367, 1, 0, loopPc));        // SOJG 1, loopPc
  cpu.writeMem(pc++, insn(0o202, 8, 0, 0o70));          // MOVEM 8, 0o70
  cpu.writeMem(pc++, insn(0o254, 4, 0, pc));            // HALT
  cpu.pc = 0o100;
}
