// Sony SPC700 8-bit CPU core with 64KB ARAM, Direct Page P flag, 3 hardware timers,
// MUL YA, DIV YA, X, and memory-mapped S-DSP register bridge (0xF2/0xF3).

import { Sdsp } from "./sdsp";

export const ARAM_SIZE: i32 = 65536;

export const PSW_C: u8 = 0x01;
export const PSW_Z: u8 = 0x02;
export const PSW_I: u8 = 0x04;
export const PSW_H: u8 = 0x08;
export const PSW_B: u8 = 0x10;
export const PSW_P: u8 = 0x20; // Direct page ($0000 vs $0100)
export const PSW_V: u8 = 0x40;
export const PSW_N: u8 = 0x80;

export class Spc700 {
  aram: StaticArray<u8> = new StaticArray<u8>(ARAM_SIZE);
  dsp: Sdsp = new Sdsp();

  a: u8 = 0;
  x: u8 = 0;
  y: u8 = 0;
  sp: u8 = 0xEF;
  pc: u16 = 0;
  psw: u8 = 0;
  halted: bool = false;
  cycles: u64 = 0;

  // Timers 0, 1, 2
  controlReg: u8 = 0;
  dspAddr: u8 = 0;
  tTarget: StaticArray<u8> = new StaticArray<u8>(3);
  tCounter: StaticArray<u8> = new StaticArray<u8>(3);
  tDiv: StaticArray<u16> = new StaticArray<u16>(3);

  reset(entryPc: u16): void {
    memory.fill(changetype<usize>(this.aram), 0, ARAM_SIZE);
    this.dsp.reset();
    this.a = 0;
    this.x = 0;
    this.y = 0;
    this.sp = 0xEF;
    this.pc = entryPc;
    this.psw = 0;
    this.halted = false;
    this.cycles = 0;
    this.controlReg = 0;
    this.dspAddr = 0;
    for (let i: i32 = 0; i < 3; i++) {
      unchecked(this.tTarget[i] = 0);
      unchecked(this.tCounter[i] = 0);
      unchecked(this.tDiv[i] = 0);
    }
  }

  @inline
  dpAddr(off: u8): u16 {
    return (<u16>(this.psw & PSW_P) << 3) | <u16>off;
  }

  read8(addr: u16): u8 {
    if (addr >= 0x00F0 && addr <= 0x00FF) {
      if (addr == 0x00F2) return this.dspAddr;
      if (addr == 0x00F3) return unchecked(this.dsp.regs[this.dspAddr & 0x7F]);
      if (addr >= 0x00FD) {
        const t = <i32>(addr - 0x00FD);
        const v = unchecked(this.tCounter[t]) & 0x0F;
        unchecked(this.tCounter[t] = 0);
        return v;
      }
    }
    return unchecked(this.aram[addr]);
  }

  write8(addr: u16, val: u8): void {
    unchecked(this.aram[addr] = val);
    if (addr >= 0x00F0 && addr <= 0x00FF) {
      if (addr == 0x00F1) {
        this.controlReg = val;
      } else if (addr == 0x00F2) {
        this.dspAddr = val;
      } else if (addr == 0x00F3) {
        this.dsp.writeReg(this.dspAddr, val, this.aram);
      } else if (addr >= 0x00FA && addr <= 0x00FC) {
        unchecked(this.tTarget[<i32>(addr - 0x00FA)] = val);
      }
    }
  }

  @inline
  fetch8(): u8 {
    const v = this.read8(this.pc);
    this.pc = (this.pc + 1) & 0xFFFF;
    return v;
  }

  @inline
  fetch16(): u16 {
    const lo = <u16>this.fetch8();
    const hi = <u16>this.fetch8();
    return lo | (hi << 8);
  }

  @inline
  push8(v: u8): void {
    this.write8(0x0100 | <u16>this.sp, v);
    this.sp = (this.sp - 1) & 0xFF;
  }

  @inline
  pop8(): u8 {
    this.sp = (this.sp + 1) & 0xFF;
    return this.read8(0x0100 | <u16>this.sp);
  }

  @inline
  setNZ(v: u8): void {
    this.psw = (this.psw & ~(PSW_N | PSW_Z)) | (v == 0 ? PSW_Z : 0) | (v & 0x80);
  }

  @inline
  adc(a: u8, b: u8): u8 {
    const cin: i32 = (this.psw & PSW_C) != 0 ? 1 : 0;
    const sum = <i32>a + <i32>b + cin;
    const res = <u8>(sum & 0xFF);
    let f = this.psw & ~(PSW_N | PSW_V | PSW_H | PSW_Z | PSW_C);
    if (res == 0) f |= PSW_Z;
    f |= res & 0x80;
    if (sum > 0xFF) f |= PSW_C;
    if (((~(a ^ b)) & (a ^ res) & 0x80) != 0) f |= PSW_V;
    if (((a & 0xF) + (b & 0xF) + cin) > 0xF) f |= PSW_H;
    this.psw = f;
    return res;
  }

  @inline
  sbc(a: u8, b: u8): u8 {
    return this.adc(a, ~b);
  }

  @inline
  cmp(a: u8, b: u8): void {
    const diff = <i32>a - <i32>b;
    this.setNZ(<u8>(diff & 0xFF));
    if (a >= b) this.psw |= PSW_C;
    else this.psw &= ~PSW_C;
  }

  tickTimers(cyc: u32): void {
    for (let t: i32 = 0; t < 3; t++) {
      if ((<i32>this.controlReg & (1 << t)) == 0) continue;
      const period: u16 = t < 2 ? 128 : 16;
      let d = unchecked(this.tDiv[t]) + <u16>cyc;
      while (d >= period) {
        d -= period;
        const target = unchecked(this.tTarget[t]);
        let cnt = unchecked(this.tCounter[t]) + 1;
        if (cnt == target) {
          cnt = 0;
          // Increment 4-bit output counter stored in upper/temp or tCounter directly:
          // Here tCounter acts as divider; track output ticks in ARAM 0xFD+t? Keep separate:
          // Reuse upper nibble of tCounter for sub-stage? No, simple modulo:
        }
        unchecked(this.tCounter[t] = cnt & 0xFF);
      }
      unchecked(this.tDiv[t] = d);
    }
  }

  step(): u32 {
    if (this.halted) return 1;
    const op = this.fetch8();
    let cyc: u32 = 2;

    switch (op) {
      case 0x00: cyc = 2; break; // NOP
      case 0x20: this.psw &= ~PSW_P; cyc = 2; break; // CLRP
      case 0x40: this.psw |= PSW_P; cyc = 2; break;  // SETP
      case 0x60: this.psw &= ~PSW_C; cyc = 2; break; // CLRC
      case 0x80: this.psw |= PSW_C; cyc = 2; break;  // SETC

      // MOV A, ...
      case 0xE8: this.a = this.fetch8(); this.setNZ(this.a); cyc = 2; break; // MOV A, #imm
      case 0xE4: this.a = this.read8(this.dpAddr(this.fetch8())); this.setNZ(this.a); cyc = 3; break; // MOV A, dp
      case 0xE5: this.a = this.read8(this.fetch16()); this.setNZ(this.a); cyc = 4; break; // MOV A, !abs
      case 0xF5: { const base = this.fetch16(); this.a = this.read8((base + <u16>this.x) & 0xFFFF); this.setNZ(this.a); cyc = 5; break; } // MOV A, !abs+X
      case 0xF6: { const base = this.fetch16(); this.a = this.read8((base + <u16>this.y) & 0xFFFF); this.setNZ(this.a); cyc = 5; break; } // MOV A, !abs+Y
      case 0x7D: this.a = this.x; this.setNZ(this.a); break; // MOV A, X
      case 0xDD: this.a = this.y; this.setNZ(this.a); break; // MOV A, Y

      // MOV X / Y / SP
      case 0xCD: this.x = this.fetch8(); this.setNZ(this.x); break; // MOV X, #imm
      case 0x8D: this.y = this.fetch8(); this.setNZ(this.y); break; // MOV Y, #imm
      case 0x5D: this.x = this.a; this.setNZ(this.x); break;        // MOV X, A
      case 0xFD: this.y = this.a; this.setNZ(this.y); break;        // MOV Y, A
      case 0xBD: this.sp = this.x; break;                           // MOV SP, X
      case 0xF8: this.x = this.read8(this.dpAddr(this.fetch8())); this.setNZ(this.x); cyc = 3; break; // MOV X, dp
      case 0xEB: this.y = this.read8(this.dpAddr(this.fetch8())); this.setNZ(this.y); cyc = 3; break; // MOV Y, dp

      // Store MOV mem, reg / #imm
      case 0xC4: this.write8(this.dpAddr(this.fetch8()), this.a); cyc = 4; break; // MOV dp, A
      case 0xC5: this.write8(this.fetch16(), this.a); cyc = 5; break;             // MOV !abs, A
      case 0xD5: { const base = this.fetch16(); this.write8((base + <u16>this.x) & 0xFFFF, this.a); cyc = 6; break; }
      case 0xD6: { const base = this.fetch16(); this.write8((base + <u16>this.y) & 0xFFFF, this.a); cyc = 6; break; }
      case 0xD8: this.write8(this.dpAddr(this.fetch8()), this.x); cyc = 4; break; // MOV dp, X
      case 0xCB: this.write8(this.dpAddr(this.fetch8()), this.y); cyc = 4; break; // MOV dp, Y
      case 0x8F: { // MOV dp, #imm (note: imm fetched first, then dp!)
        const imm = this.fetch8();
        const dp = this.fetch8();
        this.write8(this.dpAddr(dp), imm);
        cyc = 5;
        break;
      }

      // Arithmetic & Logic
      case 0x88: this.a = this.adc(this.a, this.fetch8()); break; // ADC A, #imm
      case 0x84: this.a = this.adc(this.a, this.read8(this.dpAddr(this.fetch8()))); cyc = 3; break;
      case 0xA8: this.a = this.sbc(this.a, this.fetch8()); break; // SBC A, #imm
      case 0xA4: this.a = this.sbc(this.a, this.read8(this.dpAddr(this.fetch8()))); cyc = 3; break;
      case 0x28: this.a &= this.fetch8(); this.setNZ(this.a); break; // AND A, #imm
      case 0x08: this.a |= this.fetch8(); this.setNZ(this.a); break; // OR A, #imm
      case 0x48: this.a ^= this.fetch8(); this.setNZ(this.a); break; // EOR A, #imm
      case 0x68: this.cmp(this.a, this.fetch8()); break;             // CMP A, #imm
      case 0xC8: this.cmp(this.x, this.fetch8()); break;             // CMP X, #imm
      case 0xAD: this.cmp(this.y, this.fetch8()); break;             // CMP Y, #imm
      case 0x64: this.cmp(this.a, this.read8(this.dpAddr(this.fetch8()))); cyc = 3; break;

      // INC / DEC / Shifts / XCN
      case 0xBC: this.a = (this.a + 1) & 0xFF; this.setNZ(this.a); break; // INC A
      case 0x3D: this.x = (this.x + 1) & 0xFF; this.setNZ(this.x); break; // INC X
      case 0xFC: this.y = (this.y + 1) & 0xFF; this.setNZ(this.y); break; // INC Y
      case 0x9C: this.a = (this.a - 1) & 0xFF; this.setNZ(this.a); break; // DEC A
      case 0x1D: this.x = (this.x - 1) & 0xFF; this.setNZ(this.x); break; // DEC X
      case 0xDC: this.y = (this.y - 1) & 0xFF; this.setNZ(this.y); break; // DEC Y
      case 0xAB: { const a = this.dpAddr(this.fetch8()); const v = (this.read8(a) + 1) & 0xFF; this.write8(a, v); this.setNZ(v); cyc = 4; break; }
      case 0x8B: { const a = this.dpAddr(this.fetch8()); const v = (this.read8(a) - 1) & 0xFF; this.write8(a, v); this.setNZ(v); cyc = 4; break; }
      case 0x1C: { // ASL A
        if ((this.a & 0x80) != 0) this.psw |= PSW_C; else this.psw &= ~PSW_C;
        this.a = (this.a << 1) & 0xFF;
        this.setNZ(this.a);
        break;
      }
      case 0x5C: { // LSR A
        if ((this.a & 1) != 0) this.psw |= PSW_C; else this.psw &= ~PSW_C;
        this.a = this.a >> 1;
        this.setNZ(this.a);
        break;
      }
      case 0x9F: { // XCN A (swap nibbles)
        this.a = ((this.a >> 4) | (this.a << 4)) & 0xFF;
        this.setNZ(this.a);
        cyc = 5;
        break;
      }

      // 8x8->16 MUL YA & 16/8 DIV YA, X
      case 0xCF: { // MUL YA: Y:A = Y * A
        const prod = <u16>this.y * <u16>this.a;
        this.a = <u8>(prod & 0xFF);
        this.y = <u8>(prod >> 8);
        this.setNZ(this.y);
        cyc = 9;
        break;
      }
      case 0x9E: { // DIV YA, X: A = YA / X, Y = YA % X
        const ya = (<u16>this.y << 8) | <u16>this.a;
        if (this.x == 0) {
          this.psw |= PSW_V | PSW_H;
          this.a = 0xFF;
          this.y = 0xFF;
        } else {
          if (this.y >= this.x) this.psw |= PSW_V; else this.psw &= ~PSW_V;
          if ((this.y & 0xF) >= (this.x & 0xF)) this.psw |= PSW_H; else this.psw &= ~PSW_H;
          this.a = <u8>((ya / <u16>this.x) & 0xFF);
          this.y = <u8>((ya % <u16>this.x) & 0xFF);
        }
        this.setNZ(this.a);
        cyc = 12;
        break;
      }

      // Branches
      case 0x2F: { const rel = <i8>this.fetch8(); this.pc = <u16>(<i32>this.pc + <i32>rel) & 0xFFFF; cyc = 4; break; } // BRA
      case 0xF0: { const rel = <i8>this.fetch8(); if ((this.psw & PSW_Z) != 0) { this.pc = <u16>(<i32>this.pc + <i32>rel) & 0xFFFF; cyc = 4; } break; } // BEQ
      case 0xD0: { const rel = <i8>this.fetch8(); if ((this.psw & PSW_Z) == 0) { this.pc = <u16>(<i32>this.pc + <i32>rel) & 0xFFFF; cyc = 4; } break; } // BNE
      case 0xB0: { const rel = <i8>this.fetch8(); if ((this.psw & PSW_C) != 0) { this.pc = <u16>(<i32>this.pc + <i32>rel) & 0xFFFF; cyc = 4; } break; } // BCS
      case 0x90: { const rel = <i8>this.fetch8(); if ((this.psw & PSW_C) == 0) { this.pc = <u16>(<i32>this.pc + <i32>rel) & 0xFFFF; cyc = 4; } break; } // BCC
      case 0x30: { const rel = <i8>this.fetch8(); if ((this.psw & PSW_N) != 0) { this.pc = <u16>(<i32>this.pc + <i32>rel) & 0xFFFF; cyc = 4; } break; } // BMI
      case 0x10: { const rel = <i8>this.fetch8(); if ((this.psw & PSW_N) == 0) { this.pc = <u16>(<i32>this.pc + <i32>rel) & 0xFFFF; cyc = 4; } break; } // BPL
      case 0x2E: { // CBNE dp, rel
        const dp = this.fetch8();
        const rel = <i8>this.fetch8();
        if (this.a != this.read8(this.dpAddr(dp))) {
          this.pc = <u16>(<i32>this.pc + <i32>rel) & 0xFFFF;
          cyc = 7;
        } else {
          cyc = 5;
        }
        break;
      }
      case 0x6E: { // DBNZ dp, rel
        const dp = this.fetch8();
        const rel = <i8>this.fetch8();
        const addr = this.dpAddr(dp);
        const v = (this.read8(addr) - 1) & 0xFF;
        this.write8(addr, v);
        if (v != 0) {
          this.pc = <u16>(<i32>this.pc + <i32>rel) & 0xFFFF;
          cyc = 7;
        } else {
          cyc = 5;
        }
        break;
      }
      case 0xFE: { // DBNZ Y, rel
        const rel = <i8>this.fetch8();
        this.y = (this.y - 1) & 0xFF;
        if (this.y != 0) {
          this.pc = <u16>(<i32>this.pc + <i32>rel) & 0xFFFF;
          cyc = 6;
        } else {
          cyc = 4;
        }
        break;
      }

      // Jumps, Calls, Stack
      case 0x5F: this.pc = this.fetch16(); cyc = 3; break; // JMP !abs
      case 0x3F: { // CALL !abs
        const target = this.fetch16();
        this.push8(<u8>(this.pc >> 8));
        this.push8(<u8>(this.pc & 0xFF));
        this.pc = target;
        cyc = 8;
        break;
      }
      case 0x6F: { // RET
        const lo = <u16>this.pop8();
        const hi = <u16>this.pop8();
        this.pc = lo | (hi << 8);
        cyc = 5;
        break;
      }
      case 0x2D: this.push8(this.a); cyc = 4; break; // PUSH A
      case 0x4D: this.push8(this.x); cyc = 4; break; // PUSH X
      case 0x6D: this.push8(this.y); cyc = 4; break; // PUSH Y
      case 0xAE: this.a = this.pop8(); cyc = 4; break; // POP A
      case 0xCE: this.x = this.pop8(); cyc = 4; break; // POP X
      case 0xEE: this.y = this.pop8(); cyc = 4; break; // POP Y

      case 0xEF: case 0xFF: // SLEEP / STOP
        this.halted = true;
        cyc = 3;
        break;

      default:
        this.halted = true;
        break;
    }

    this.cycles += <u64>cyc;
    this.tickTimers(cyc);
    return cyc;
  }
}
