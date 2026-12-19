// DEC PDP-10 KA10 CPU core: 4K x 36-bit core memory + 16 fast accumulators,
// effective address calculation, halfword ops, byte pointers, PUSHJ/POPJ, BLT, XCT.

import {
  MASK36, SIGN36, MASK18,
  mask36, sext36, sext18, leftHalf, rightHalf, packHalves,
  FLAG_AROV, FLAG_CRY0, FLAG_CRY1, FLAG_BIS, FLAG_TRAP1,
  add36, sub36, neg36, mul36, imul36, idiv36, ash36, lsh36, rot36, jffo36,
  gAluRes, gMulRes,
} from "./word36";
import {
  bpPos, bpSize, incrementBytePtr, extractByte, depositByte,
} from "./byte_ptr";

export const MEM_WORDS: i32 = 4096;

export class Ka10Cpu {
  // 4K x 36-bit words; addresses 0..15 ARE the 16 accumulators in KA10 architecture.
  mem: StaticArray<u64> = new StaticArray<u64>(MEM_WORDS);
  pc: u32 = 0;
  flags: u32 = 0;
  halted: bool = false;
  cycles: u64 = 0;
  byteOps: u32 = 0;
  pushjDepth: u32 = 0;
  maxPushjDepth: u32 = 0;
  trapCount: u32 = 0;

  reset(): void {
    // Bulk-memory fill to zero 4K x 8 bytes cleanly (exercises Wasm bulk-memory)
    memory.fill(changetype<usize>(this.mem), 0, MEM_WORDS * sizeof<u64>());
    this.pc = 0;
    this.flags = 0;
    this.halted = false;
    this.cycles = 0;
    this.byteOps = 0;
    this.pushjDepth = 0;
    this.maxPushjDepth = 0;
    this.trapCount = 0;
  }

  @inline
  readMem(addr: u32): u64 {
    return unchecked(this.mem[addr & 0xFFF]) & MASK36;
  }

  @inline
  writeMem(addr: u32, val: u64): void {
    unchecked(this.mem[addr & 0xFFF] = val & MASK36);
  }

  @inline
  readAc(ac: u32): u64 {
    return unchecked(this.mem[ac & 0xF]) & MASK36;
  }

  @inline
  writeAc(ac: u32, val: u64): void {
    unchecked(this.mem[ac & 0xF] = val & MASK36);
  }

  // Resolve effective address (I, X, Y) with multi-level indirection
  resolveEA(word: u64): u32 {
    let cur = word;
    for (let depth: i32 = 0; depth < 16; depth++) {
      const idx = <u32>((cur >> 18) & 0xF);
      let y = <u32>(cur & MASK18);
      if (idx != 0) {
        y = (y + <u32>(this.readAc(idx) & MASK18)) & 0x3FFFF;
      }
      const indirect = ((cur >> 22) & 1) != 0;
      if (!indirect) return y;
      cur = this.readMem(y);
    }
    return <u32>(cur & MASK18);
  }

  // Resolve byte pointer effective address without modifying the pointer itself
  resolveByteEA(bpAddr: u32): u32 {
    const bp = this.readMem(bpAddr);
    return this.resolveEA(bp);
  }

  @inline
  pcWord(addr: u32): u64 {
    return ((<u64>this.flags) << 18) | (<u64>(addr & 0x3FFFF));
  }

  @inline
  skipNext(): void {
    this.pc = (this.pc + 1) & 0x3FFFF;
  }

  @inline
  testCondition(cond: u32, val: u64): bool {
    const s = sext36(val);
    switch (cond & 7) {
      case 0: return false;      // never
      case 1: return s < 0;      // L
      case 2: return s == 0;     // E
      case 3: return s <= 0;     // LE
      case 4: return true;       // A (always)
      case 5: return s >= 0;     // GE
      case 6: return s != 0;     // N
      case 7: return s > 0;      // G
      default: return false;
    }
  }

  // Halfword move family: opcodes 0o500..0o577
  execHalfword(op: u32, ac: u32, ea: u32): void {
    // Bit layout of opcode 0o5xx:
    // bit 5 (040): 0 = swap? Wait:
    // 0500..0537: HLL/HRL/HLR/HRR? Let's decode DEC standard bits cleanly:
    // op & 0700 == 0500
    // bit 5 (32): 0=left-to-left or right-to-left? Actually:
    // 050x: HLL, 051x: HRL, 052x: HLLZ, 053x: HRLZ? No:
    // Standard PDP-10 5xx encoding:
    //   bits 3..4 of 9-bit op:
    //     0500-0507: HLL  (L<-L)   | 0510-0517: HRL  (L<-R)
    //     0520-0527: HLLZ (L<-L,0) | 0530-0537: HRLZ (L<-R,0)
    //     0540-0547: HLLO (L<-L,1) | 0550-0557: HRLO (L<-R,1)
    //     0560-0567: HLLE (L<-L,E) | 0570-0577: HRLE (L<-R,E)
    // Wait, where are HRR/HLR? Standard PDP-10 halfwords are 0o500..0o577:
    //   bit 2 (0o040): 0 = source->Left (HLL/HRL), 1 = source->Right (HLR/HRR)
    //   bit 3 (0o020) & bit 4 (0o010): fill mode 00=none, 01=Z, 10=O, 11=E... wait:
    //   Actually DEC PDP-10 opcode bits (0..8):
    //   0500 HLL, 0504 HRL? No, 0500..0503 = HLL, HLLI, HLLM, HLLS!
    //   0504 HRL, 0505 HRLI, 0506 HRLM, 0507 HRLS
    //   0510 HLLZ, 0514 HRLZ
    //   0520 HLLO, 0524 HRLO
    //   0530 HLLE, 0534 HRLE
    //   0540 HRR, 0544 HLR
    //   0550 HRRZ, 0554 HLRZ
    //   0560 HRRO, 0564 HLRO
    //   0570 HRRE, 0574 HLRE
    const mode = op & 3;         // 0=none(AC), 1=I(imm), 2=M(mem), 3=S(self)
    const swap = (op & 4) != 0;  // 0=same half, 1=cross half
    const fill = (op >> 3) & 3;  // 0=preserve other half, 1=zero, 2=ones, 3=sign-extend
    const destRight = (op & 0o040) != 0; // 0=dest Left, 1=dest Right

    const srcWord: u64 = mode == 1 ? <u64>ea : this.readMem(ea);
    let srcHalf: u64;
    if (!destRight) {
      srcHalf = swap ? rightHalf(srcWord) : leftHalf(srcWord);
    } else {
      srcHalf = swap ? leftHalf(srcWord) : rightHalf(srcWord);
    }

    const oldDest: u64 = (mode == 2 || mode == 3) ? this.readMem(ea) : this.readAc(ac);
    let otherHalf: u64;
    if (fill == 0) {
      otherHalf = destRight ? leftHalf(oldDest) : rightHalf(oldDest);
    } else if (fill == 1) {
      otherHalf = 0;
    } else if (fill == 2) {
      otherHalf = MASK18;
    } else {
      otherHalf = (srcHalf & 0x20000) != 0 ? MASK18 : 0;
    }

    const result = destRight
      ? packHalves(otherHalf, srcHalf)
      : packHalves(srcHalf, otherHalf);

    if (mode == 0 || mode == 1) {
      this.writeAc(ac, result);
    } else if (mode == 2) {
      this.writeMem(ea, result);
    } else {
      this.writeMem(ea, result);
      if (ac != 0) this.writeAc(ac, result);
    }
  }

  // Test/Modify/Skip family (0o600..0o677): TRxx, TLxx, TDxx, TSxx
  execTestBit(op: u32, ac: u32, ea: u32): void {
    const immMode = (op & 0o010) == 0; // 600..607, 620..627, 640..647, 660..667 -> wait:
    // Actually: 600 TRN, 601 TLN, 602 TRNE, 603 TLNE, 604 TRNA, 605 TLNA, 606 TRNN, 607 TLNN
    //           610 TDN, 611 TSN, ...
    // bit 0 (001): 0=right/direct, 1=left/swap
    // bit 3 (010): 0=immediate (TR/TL), 1=memory (TD/TS)
    // bits 1..2 (006): test condition: 0=Never, 2=Equal(all masked 0), 4=Always, 6=NotEqual(any masked 1)
    // bits 4..5 (060): modify action: 0=No-op, 1(020)=Zero, 2(040)=Complement, 3(060)=One
    const leftOrSwap = (op & 1) != 0;
    const isMem = (op & 0o010) != 0;
    const testCond = (op >> 1) & 3;
    const modAct = (op >> 4) & 3;

    let mask: u64;
    if (!isMem) {
      mask = leftOrSwap ? ((<u64>ea) << 18) : <u64>ea;
    } else {
      const m = this.readMem(ea);
      mask = leftOrSwap ? (((m & MASK18) << 18) | ((m >> 18) & MASK18)) : m;
    }

    const acVal = this.readAc(ac);
    const masked = acVal & mask;

    let doSkip = false;
    if (testCond == 1) doSkip = (masked == 0);
    else if (testCond == 2) doSkip = true;
    else if (testCond == 3) doSkip = (masked != 0);

    let newAc = acVal;
    if (modAct == 1) newAc = acVal & ~mask;
    else if (modAct == 2) newAc = acVal ^ mask;
    else if (modAct == 3) newAc = acVal | mask;
    this.writeAc(ac, newAc & MASK36);

    if (doSkip) this.skipNext();
  }

  step(): void {
    if (this.halted) return;
    const curPc = this.pc;
    const instr = this.readMem(curPc);
    this.pc = (curPc + 1) & 0x3FFFF;
    this.cycles++;

    const op = <u32>((instr >> 27) & 0x1FF);
    const ac = <u32>((instr >> 23) & 0xF);
    const ea = this.resolveEA(instr);

    // 000: HALT / UUO
    if (op == 0) {
      this.halted = true;
      return;
    }

    // Halfword ops 0500..0577
    if (op >= 0o500 && op <= 0o577) {
      this.execHalfword(op, ac, ea);
      return;
    }

    // Test bit ops 0600..0677
    if (op >= 0o600 && op <= 0o677) {
      this.execTestBit(op, ac, ea);
      return;
    }

    switch (op) {
      // Byte pointer instructions (0133..0137)
      case 0o133: { // IBP
        if ((this.flags & FLAG_BIS) != 0) {
          this.flags &= ~FLAG_BIS;
        } else {
          this.writeMem(ea, incrementBytePtr(this.readMem(ea)));
        }
        this.byteOps++;
        break;
      }
      case 0o134: { // ILDB
        let bp = this.readMem(ea);
        if ((this.flags & FLAG_BIS) != 0) {
          this.flags &= ~FLAG_BIS;
        } else {
          bp = incrementBytePtr(bp);
          this.writeMem(ea, bp);
        }
        const targetAddr = this.resolveEA(bp);
        const word = this.readMem(targetAddr);
        this.writeAc(ac, extractByte(word, bpPos(bp), bpSize(bp)));
        this.byteOps++;
        break;
      }
      case 0o135: { // LDB
        const bp = this.readMem(ea);
        const targetAddr = this.resolveEA(bp);
        const word = this.readMem(targetAddr);
        this.writeAc(ac, extractByte(word, bpPos(bp), bpSize(bp)));
        this.byteOps++;
        break;
      }
      case 0o136: { // IDPB
        let bp = this.readMem(ea);
        if ((this.flags & FLAG_BIS) != 0) {
          this.flags &= ~FLAG_BIS;
        } else {
          bp = incrementBytePtr(bp);
          this.writeMem(ea, bp);
        }
        const targetAddr = this.resolveEA(bp);
        const word = this.readMem(targetAddr);
        const updated = depositByte(word, this.readAc(ac), bpPos(bp), bpSize(bp));
        this.writeMem(targetAddr, updated);
        this.byteOps++;
        break;
      }
      case 0o137: { // DPB
        const bp = this.readMem(ea);
        const targetAddr = this.resolveEA(bp);
        const word = this.readMem(targetAddr);
        const updated = depositByte(word, this.readAc(ac), bpPos(bp), bpSize(bp));
        this.writeMem(targetAddr, updated);
        this.byteOps++;
        break;
      }

      // Full-word moves (0200..0217)
      case 0o200: this.writeAc(ac, this.readMem(ea)); break; // MOVE
      case 0o201: this.writeAc(ac, <u64>ea); break;          // MOVEI
      case 0o202: this.writeMem(ea, this.readAc(ac)); break; // MOVEM
      case 0o203: { // MOVES
        const v = this.readMem(ea);
        this.writeMem(ea, v);
        if (ac != 0) this.writeAc(ac, v);
        break;
      }
      case 0o204: { // MOVS (swap halves)
        const v = this.readMem(ea);
        this.writeAc(ac, packHalves(rightHalf(v), leftHalf(v)));
        break;
      }
      case 0o205: { // MOVSI
        this.writeAc(ac, (<u64>ea) << 18);
        break;
      }
      case 0o210: { // MOVN
        neg36(this.readMem(ea));
        this.flags |= gAluRes.flagsSet;
        this.writeAc(ac, gAluRes.val);
        break;
      }
      case 0o211: { // MOVNI
        neg36(<u64>ea);
        this.flags |= gAluRes.flagsSet;
        this.writeAc(ac, gAluRes.val);
        break;
      }
      case 0o214: { // MOVM (magnitude)
        const v = this.readMem(ea);
        if ((v & SIGN36) != 0) {
          neg36(v);
          this.flags |= gAluRes.flagsSet;
          this.writeAc(ac, gAluRes.val);
        } else {
          this.writeAc(ac, v);
        }
        break;
      }

      // Multiply & Divide (0220..0237)
      case 0o220: { // IMUL
        imul36(this.readAc(ac), this.readMem(ea));
        this.flags |= gAluRes.flagsSet;
        this.writeAc(ac, gAluRes.val);
        break;
      }
      case 0o221: { // IMULI
        imul36(this.readAc(ac), sext18(<u64>ea));
        this.flags |= gAluRes.flagsSet;
        this.writeAc(ac, gAluRes.val);
        break;
      }
      case 0o224: { // MUL
        mul36(this.readAc(ac), this.readMem(ea));
        if (gMulRes.overflow) this.flags |= FLAG_AROV | FLAG_TRAP1;
        this.writeAc(ac, gMulRes.hi);
        this.writeAc((ac + 1) & 0xF, gMulRes.lo);
        break;
      }
      case 0o225: { // MULI
        mul36(this.readAc(ac), sext18(<u64>ea));
        if (gMulRes.overflow) this.flags |= FLAG_AROV | FLAG_TRAP1;
        this.writeAc(ac, gMulRes.hi);
        this.writeAc((ac + 1) & 0xF, gMulRes.lo);
        break;
      }
      case 0o230: { // IDIV
        if (idiv36(this.readAc(ac), this.readMem(ea))) {
          this.writeAc(ac, gMulRes.hi);
          this.writeAc((ac + 1) & 0xF, gMulRes.lo);
        } else {
          this.flags |= FLAG_AROV | FLAG_TRAP1;
        }
        break;
      }
      case 0o231: { // IDIVI
        if (idiv36(this.readAc(ac), sext18(<u64>ea))) {
          this.writeAc(ac, gMulRes.hi);
          this.writeAc((ac + 1) & 0xF, gMulRes.lo);
        } else {
          this.flags |= FLAG_AROV | FLAG_TRAP1;
        }
        break;
      }

      // Shifts & Bitwise & Control (0240..0277)
      case 0o240: { // ASH
        const sh = <i32>sext36(sext18(<u64>ea));
        this.writeAc(ac, ash36(this.readAc(ac), sh));
        break;
      }
      case 0o241: { // ROT
        const sh = <i32>sext36(sext18(<u64>ea));
        this.writeAc(ac, rot36(this.readAc(ac), sh));
        break;
      }
      case 0o242: { // LSH
        const sh = <i32>sext36(sext18(<u64>ea));
        this.writeAc(ac, lsh36(this.readAc(ac), sh));
        break;
      }
      case 0o243: { // JFFO
        const w = this.readAc(ac);
        if (w == 0) {
          this.writeAc((ac + 1) & 0xF, 0);
        } else {
          this.writeAc((ac + 1) & 0xF, <u64>jffo36(w));
          this.pc = ea;
        }
        break;
      }
      case 0o250: { // EXCH
        const tmp = this.readAc(ac);
        this.writeAc(ac, this.readMem(ea));
        this.writeMem(ea, tmp);
        break;
      }
      case 0o251: { // BLT: AC = (src << 18) | dst_start; EA = dst_end
        const p = this.readAc(ac);
        let src = <u32>leftHalf(p);
        let dst = <u32>rightHalf(p);
        const end = ea;
        while (dst <= end) {
          this.writeMem(dst, this.readMem(src));
          if (dst == end) break;
          src = (src + 1) & 0xFFF;
          dst = (dst + 1) & 0xFFF;
        }
        this.writeAc(ac, packHalves(<u64>((src + 1) & 0x3FFFF), <u64>((dst + 1) & 0x3FFFF)));
        break;
      }
      case 0o254: { // JRST
        if ((ac & 4) != 0) this.halted = true; // JRST 4, = HALT
        this.pc = ea;
        break;
      }
      case 0o255: { // JFCL
        const mask = ac << 14;
        if ((this.flags & mask) != 0) {
          this.flags &= ~mask;
          this.pc = ea;
        }
        break;
      }
      case 0o256: { // XCT (execute instruction at EA)
        const xInstr = this.readMem(ea);
        // Temporarily stash and execute single non-XCT instruction
        const savedPc = this.pc;
        this.pc = ea;
        const xOp = <u32>((xInstr >> 27) & 0x1FF);
        if (xOp != 0o256 && xOp != 0) {
          this.step();
          if (this.pc == ((ea + 1) & 0x3FFFF)) {
            this.pc = savedPc;
          } else if (this.pc == ((ea + 2) & 0x3FFFF)) {
            this.pc = (savedPc + 1) & 0x3FFFF;
          }
        } else {
          this.pc = savedPc;
        }
        break;
      }

      // Stack operations (0260..0267)
      case 0o260: { // PUSHJ
        const spOld = this.readAc(ac);
        const newLh = (leftHalf(spOld) + 1) & MASK18;
        const newRh = (rightHalf(spOld) + 1) & MASK18;
        this.writeMem(<u32>newRh, this.pcWord(this.pc));
        this.writeAc(ac, packHalves(newLh, newRh));
        this.pc = ea;
        this.pushjDepth++;
        if (this.pushjDepth > this.maxPushjDepth) {
          this.maxPushjDepth = this.pushjDepth;
        }
        break;
      }
      case 0o261: { // PUSH
        const spOld = this.readAc(ac);
        const newLh = (leftHalf(spOld) + 1) & MASK18;
        const newRh = (rightHalf(spOld) + 1) & MASK18;
        this.writeMem(<u32>newRh, this.readMem(ea));
        this.writeAc(ac, packHalves(newLh, newRh));
        break;
      }
      case 0o262: { // POP
        const spOld = this.readAc(ac);
        const rh = rightHalf(spOld);
        this.writeMem(ea, this.readMem(<u32>rh));
        const newLh = (leftHalf(spOld) - 1) & MASK18;
        const newRh = (rh - 1) & MASK18;
        this.writeAc(ac, packHalves(newLh, newRh));
        break;
      }
      case 0o263: { // POPJ
        const spOld = this.readAc(ac);
        const rh = rightHalf(spOld);
        const retWord = this.readMem(<u32>rh);
        const newLh = (leftHalf(spOld) - 1) & MASK18;
        const newRh = (rh - 1) & MASK18;
        this.writeAc(ac, packHalves(newLh, newRh));
        this.pc = <u32>(retWord & MASK18);
        if (this.pushjDepth > 0) this.pushjDepth--;
        break;
      }
      case 0o264: { // JSR
        this.writeMem(ea, this.pcWord(this.pc));
        this.pc = (ea + 1) & 0x3FFFF;
        break;
      }
      case 0o265: { // JSP
        this.writeAc(ac, this.pcWord(this.pc));
        this.pc = ea;
        break;
      }

      // ADD / SUB (0270..0277)
      case 0o270: { // ADD
        add36(this.readAc(ac), this.readMem(ea));
        this.flags |= gAluRes.flagsSet;
        this.writeAc(ac, gAluRes.val);
        break;
      }
      case 0o271: { // ADDI
        add36(this.readAc(ac), <u64>ea);
        this.flags |= gAluRes.flagsSet;
        this.writeAc(ac, gAluRes.val);
        break;
      }
      case 0o272: { // ADDM
        add36(this.readAc(ac), this.readMem(ea));
        this.flags |= gAluRes.flagsSet;
        this.writeMem(ea, gAluRes.val);
        break;
      }
      case 0o274: { // SUB
        sub36(this.readAc(ac), this.readMem(ea));
        this.flags |= gAluRes.flagsSet;
        this.writeAc(ac, gAluRes.val);
        break;
      }
      case 0o275: { // SUBI
        sub36(this.readAc(ac), <u64>ea);
        this.flags |= gAluRes.flagsSet;
        this.writeAc(ac, gAluRes.val);
        break;
      }
      case 0o276: { // SUBM
        sub36(this.readAc(ac), this.readMem(ea));
        this.flags |= gAluRes.flagsSet;
        this.writeMem(ea, gAluRes.val);
        break;
      }

      // CAIx (0300..0307) & CAMx (0310..0317)
      case 0o300: case 0o301: case 0o302: case 0o303:
      case 0o304: case 0o305: case 0o306: case 0o307: {
        const diff = sext36(this.readAc(ac)) - <i64>ea;
        const cond = op & 7;
        let ok = false;
        if (cond == 1) ok = diff < 0;
        else if (cond == 2) ok = diff == 0;
        else if (cond == 3) ok = diff <= 0;
        else if (cond == 4) ok = true;
        else if (cond == 5) ok = diff >= 0;
        else if (cond == 6) ok = diff != 0;
        else if (cond == 7) ok = diff > 0;
        if (ok) this.skipNext();
        break;
      }
      case 0o310: case 0o311: case 0o312: case 0o313:
      case 0o314: case 0o315: case 0o316: case 0o317: {
        const diff = sext36(this.readAc(ac)) - sext36(this.readMem(ea));
        const cond = op & 7;
        let ok = false;
        if (cond == 1) ok = diff < 0;
        else if (cond == 2) ok = diff == 0;
        else if (cond == 3) ok = diff <= 0;
        else if (cond == 4) ok = true;
        else if (cond == 5) ok = diff >= 0;
        else if (cond == 6) ok = diff != 0;
        else if (cond == 7) ok = diff > 0;
        if (ok) this.skipNext();
        break;
      }

      // JUMPx (0320..0327) & SKIPx (0330..0337)
      case 0o320: case 0o321: case 0o322: case 0o323:
      case 0o324: case 0o325: case 0o326: case 0o327: {
        if (this.testCondition(op & 7, this.readAc(ac))) {
          this.pc = ea;
        }
        break;
      }
      case 0o330: case 0o331: case 0o332: case 0o333:
      case 0o334: case 0o335: case 0o336: case 0o337: {
        const v = this.readMem(ea);
        if (ac != 0) this.writeAc(ac, v);
        if (this.testCondition(op & 7, v)) {
          this.skipNext();
        }
        break;
      }

      // AOJx (0340..0347) & AOSx (0350..0357)
      case 0o340: case 0o341: case 0o342: case 0o343:
      case 0o344: case 0o345: case 0o346: case 0o347: {
        add36(this.readAc(ac), 1);
        this.flags |= gAluRes.flagsSet;
        this.writeAc(ac, gAluRes.val);
        if (this.testCondition(op & 7, gAluRes.val)) {
          this.pc = ea;
        }
        break;
      }
      case 0o350: case 0o351: case 0o352: case 0o353:
      case 0o354: case 0o355: case 0o356: case 0o357: {
        add36(this.readMem(ea), 1);
        this.flags |= gAluRes.flagsSet;
        this.writeMem(ea, gAluRes.val);
        if (ac != 0) this.writeAc(ac, gAluRes.val);
        if (this.testCondition(op & 7, gAluRes.val)) {
          this.skipNext();
        }
        break;
      }

      // SOJx (0360..0367) & SOSx (0370..0377)
      case 0o360: case 0o361: case 0o362: case 0o363:
      case 0o364: case 0o365: case 0o366: case 0o367: {
        sub36(this.readAc(ac), 1);
        this.flags |= gAluRes.flagsSet;
        this.writeAc(ac, gAluRes.val);
        if (this.testCondition(op & 7, gAluRes.val)) {
          this.pc = ea;
        }
        break;
      }
      case 0o370: case 0o371: case 0o372: case 0o373:
      case 0o374: case 0o375: case 0o376: case 0o377: {
        sub36(this.readMem(ea), 1);
        this.flags |= gAluRes.flagsSet;
        this.writeMem(ea, gAluRes.val);
        if (ac != 0) this.writeAc(ac, gAluRes.val);
        if (this.testCondition(op & 7, gAluRes.val)) {
          this.skipNext();
        }
        break;
      }

      // Boolean Logic (0400..0477)
      case 0o400: this.writeAc(ac, 0); break; // SETZ
      case 0o401: this.writeAc(ac, 0); break; // SETZI
      case 0o402: this.writeMem(ea, 0); break; // SETZM
      case 0o404: this.writeAc(ac, this.readAc(ac) & this.readMem(ea)); break; // AND
      case 0o405: this.writeAc(ac, this.readAc(ac) & <u64>ea); break; // ANDI
      case 0o410: this.writeAc(ac, (~this.readAc(ac)) & this.readMem(ea)); break; // ANDCA
      case 0o420: this.writeAc(ac, this.readAc(ac) & (~this.readMem(ea)) & MASK36); break; // ANDCM
      case 0o421: this.writeAc(ac, this.readAc(ac) & (~(<u64>ea)) & MASK36); break; // ANDCMI
      case 0o430: this.writeAc(ac, this.readAc(ac) ^ this.readMem(ea)); break; // XOR
      case 0o431: this.writeAc(ac, this.readAc(ac) ^ <u64>ea); break; // XORI
      case 0o434: this.writeAc(ac, this.readAc(ac) | this.readMem(ea)); break; // IOR
      case 0o435: this.writeAc(ac, this.readAc(ac) | <u64>ea); break; // IORI
      case 0o444: this.writeAc(ac, (~(this.readAc(ac) ^ this.readMem(ea))) & MASK36); break; // EQV
      case 0o460: this.writeAc(ac, (~this.readAc(ac)) & MASK36); break; // SETCA
      case 0o474: this.writeAc(ac, MASK36); break; // SETO
      case 0o476: this.writeMem(ea, MASK36); break; // SETOM

      default:
        this.trapCount++;
        this.halted = true;
        break;
    }
  }

  run(maxCycles: u32): void {
    for (let i: u32 = 0; i < maxCycles; i++) {
      if (this.halted) break;
      this.step();
    }
  }
}
