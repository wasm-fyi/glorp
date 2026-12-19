// RISC-V RV32IM + RVV 1.0 Instruction Decoder and Executor
import {
  PROG_WORDS,
  VLEN_BITS,
  VLEN_BYTES,
  progPtr,
  pc,
  halted,
  csrVtype,
  csrVl,
  csrVstart,
  setPc,
  setHalted,
  setVtype,
  setVl,
  setVstart,
  incInstrs,
  incVecOps,
  incLmulStripes,
  incReductions,
  incMaskSkipped,
  incMemVecBytes,
  getX,
  setX,
  ramLoad8,
  ramLoad16,
  ramLoad32,
  ramStore8,
  ramStore16,
  ramStore32,
  vtypeVma,
  vtypeVta,
  vtypeVsewBits,
  vtypeLmul8,
  computeVlmax,
} from "./state";
import {
  vregBase,
  vregAddr,
  simdFillTailBytes,
  simdGather16,
  simdMergeI32,
} from "./simd_ops";

// Vector element read/write helpers across LMUL-grouped registers
@inline
function readVecElemU(baseReg: u32, idx: u32, sewBits: u32): u32 {
  let p = vregAddr(baseReg, idx, sewBits >> 3);
  if (sewBits == 8) return <u32>load<u8>(p);
  if (sewBits == 16) return <u32>load<u16>(p);
  return load<u32>(p);
}

@inline
function readVecElemS(baseReg: u32, idx: u32, sewBits: u32): i32 {
  let p = vregAddr(baseReg, idx, sewBits >> 3);
  if (sewBits == 8) return <i32>load<i8>(p);
  if (sewBits == 16) return <i32>load<i16>(p);
  return load<i32>(p);
}

@inline
function writeVecElem(baseReg: u32, idx: u32, sewBits: u32, val: u32): void {
  let p = vregAddr(baseReg, idx, sewBits >> 3);
  if (sewBits == 8) {
    store<u8>(p, <u8>(val & 0xFF));
  } else if (sewBits == 16) {
    store<u16>(p, <u16>(val & 0xFFFF));
  } else {
    store<u32>(p, val);
  }
}

@inline
function maskBit(v0Reg: u32, idx: u32): bool {
  let byteIdx = idx >> 3;
  let bitIdx = idx & 7;
  let b = <u32>load<u8>(vregBase(v0Reg) + <usize>(byteIdx & 31));
  return ((b >> bitIdx) & 1) != 0;
}

@inline
function setMaskBit(vdReg: u32, idx: u32, bitVal: bool): void {
  let ptr = vregBase(vdReg) + <usize>((idx >> 3) & 31);
  let cur = load<u8>(ptr);
  let mask = <u8>(<u32>1 << (idx & 7));
  if (bitVal) {
    store<u8>(ptr, cur | mask);
  } else {
    store<u8>(ptr, cur & ~mask);
  }
}

@inline
function signExt(val: u32, bits: u32): i32 {
  let shift = 32 - bits;
  return (<i32>(val << shift)) >> shift;
}

@inline
function sextToSew(val: u32, sewBits: u32): u32 {
  if (sewBits == 8) return val & 0xFF;
  if (sewBits == 16) return val & 0xFFFF;
  return val;
}

function applyTailAndMaskPolicy(
  vd: u32,
  sewBits: u32,
  lmul8: u32,
  vl: u32,
  vm: u32
): void {
  let groupBytes = (VLEN_BYTES * lmul8) >> 3;
  if (groupBytes < VLEN_BYTES) groupBytes = VLEN_BYTES; // Fractional LMUL still occupies 1 reg for tail policy inside VLMAX..VLEN
  let sewBytes = sewBits >> 3;
  let activeBytes = vl * sewBytes;
  if (vtypeVta(csrVtype)) {
    let regMaxBytes = ((VLEN_BYTES * lmul8) >> 3);
    if (regMaxBytes < VLEN_BYTES) regMaxBytes = VLEN_BYTES;
    if (activeBytes < regMaxBytes) {
      simdFillTailBytes(vd, activeBytes, regMaxBytes);
    }
  }
  if (vm == 0 && vtypeVma(csrVtype)) {
    for (let i: u32 = csrVstart; i < vl; i++) {
      if (!maskBit(0, i)) {
        writeVecElem(vd, i, sewBits, 0xFFFFFFFF);
      }
    }
  }
}

function execVsetvl(rd: u32, rs1: u32, avl: u32, newVtype: u32): void {
  let vlmax = computeVlmax(newVtype);
  setVtype(newVtype);
  let newVl: u32 = 0;
  if (vlmax == 0) {
    newVl = 0;
  } else if (rs1 == 0 && rd != 0) {
    newVl = vlmax;
  } else if (rs1 == 0 && rd == 0) {
    newVl = csrVl <= vlmax ? csrVl : vlmax;
  } else {
    newVl = avl <= vlmax ? avl : vlmax;
  }
  setVl(newVl);
  setVstart(0);
  setX(rd, newVl);
  incVecOps();
}

function execVecLoad(inst: u32): void {
  let vd = (inst >> 7) & 31;
  let width = (inst >> 12) & 7;
  let rs1 = (inst >> 15) & 31;
  let rs2 = (inst >> 20) & 31;
  let vm = (inst >> 25) & 1;
  let mop = (inst >> 26) & 3;
  let mew = (inst >> 28) & 1;
  let nf = (inst >> 29) & 7;
  if (mew != 0 || nf != 0) return;

  let eew: u32 = 32;
  if (width == 0) eew = 8;
  else if (width == 5) eew = 16;
  else if (width == 6) eew = 32;

  let baseAddr = getX(rs1);
  let stride = getX(rs2);
  let sewBits = vtypeVsewBits(csrVtype);
  let lmul8 = vtypeLmul8(csrVtype);
  let emul8 = (eew * lmul8) / sewBits;
  let nregs = emul8 <= 8 ? 1 : (emul8 >> 3);
  incLmulStripes(<u64>nregs);

  let eewBytes = eew >> 3;
  for (let i: u32 = csrVstart; i < csrVl; i++) {
    if (vm == 0 && !maskBit(0, i)) {
      incMaskSkipped();
      continue;
    }
    let addr: u32 = baseAddr;
    if (mop == 0) {
      addr = baseAddr + i * eewBytes;
    } else if (mop == 2) {
      addr = baseAddr + i * stride;
    } else if (mop == 1 || mop == 3) {
      let off = readVecElemU(rs2, i, sewBits);
      addr = baseAddr + off;
    }
    let val: u32 = 0;
    if (eew == 8) val = <u32>ramLoad8(addr);
    else if (eew == 16) val = <u32>ramLoad16(addr);
    else val = ramLoad32(addr);
    writeVecElem(vd, i, eew, val);
    incMemVecBytes(<u64>eewBytes);
  }
  applyTailAndMaskPolicy(vd, eew, emul8, csrVl, vm);
  setVstart(0);
  incVecOps();
}

function execVecStore(inst: u32): void {
  let vs3 = (inst >> 7) & 31;
  let width = (inst >> 12) & 7;
  let rs1 = (inst >> 15) & 31;
  let rs2 = (inst >> 20) & 31;
  let vm = (inst >> 25) & 1;
  let mop = (inst >> 26) & 3;

  let eew: u32 = 32;
  if (width == 0) eew = 8;
  else if (width == 5) eew = 16;
  else if (width == 6) eew = 32;

  let baseAddr = getX(rs1);
  let stride = getX(rs2);
  let sewBits = vtypeVsewBits(csrVtype);
  let lmul8 = vtypeLmul8(csrVtype);
  let emul8 = (eew * lmul8) / sewBits;
  let nregs = emul8 <= 8 ? 1 : (emul8 >> 3);
  incLmulStripes(<u64>nregs);

  let eewBytes = eew >> 3;
  for (let i: u32 = csrVstart; i < csrVl; i++) {
    if (vm == 0 && !maskBit(0, i)) {
      incMaskSkipped();
      continue;
    }
    let addr: u32 = baseAddr;
    if (mop == 0) {
      addr = baseAddr + i * eewBytes;
    } else if (mop == 2) {
      addr = baseAddr + i * stride;
    } else if (mop == 1 || mop == 3) {
      let off = readVecElemU(rs2, i, sewBits);
      addr = baseAddr + off;
    }
    let val = readVecElemU(vs3, i, eew);
    if (eew == 8) ramStore8(addr, <u8>val);
    else if (eew == 16) ramStore16(addr, <u16>val);
    else ramStore32(addr, val);
    incMemVecBytes(<u64>eewBytes);
  }
  setVstart(0);
  incVecOps();
}

// RVV OP-V (0x57) funct6 opcodes
export const F6_VADD: u32 = 0x00;
export const F6_VSUB: u32 = 0x02;
export const F6_VRSUB: u32 = 0x03;
export const F6_VMINU: u32 = 0x04;
export const F6_VMIN: u32 = 0x05;
export const F6_VMAXU: u32 = 0x06;
export const F6_VMAX: u32 = 0x07;
export const F6_VAND: u32 = 0x09;
export const F6_VOR: u32 = 0x0A;
export const F6_VXOR: u32 = 0x0B;
export const F6_VRGATHER: u32 = 0x0C;
export const F6_VSLIDEUP: u32 = 0x0E;
export const F6_VSLIDEDOWN: u32 = 0x0F;
export const F6_VMERGE: u32 = 0x17;
export const F6_VMSEQ: u32 = 0x18;
export const F6_VMSLTU: u32 = 0x1A;
export const F6_VMSLT: u32 = 0x1B;
export const F6_VMSLE: u32 = 0x1D;
export const F6_VSLL: u32 = 0x25;
export const F6_VSRL: u32 = 0x28;
export const F6_VSRA: u32 = 0x29;
export const F6_VNSRL: u32 = 0x2C;
export const F6_VNCLIP: u32 = 0x2F;
// OPMVV / OPMVX
export const F6_VREDSUM: u32 = 0x00;
export const F6_VREDAND: u32 = 0x01;
export const F6_VREDOR: u32 = 0x02;
export const F6_VREDMAX: u32 = 0x07;
export const F6_VCPOP: u32 = 0x10; // VWXUNARY0: vs1=16 vcpop, vs1=17 vfirst
export const F6_VFIRST: u32 = 0x10;
export const F6_VMAND: u32 = 0x19;
export const F6_VMOR: u32 = 0x1A;
export const F6_VMXOR: u32 = 0x1B;
export const F6_VMUL: u32 = 0x25;
export const F6_VMULH: u32 = 0x27;
export const F6_VMACC: u32 = 0x2D;
export const F6_VNMSAC: u32 = 0x2F;
export const F6_VWMUL: u32 = 0x3B;

function execOpV(inst: u32): void {
  let vd = (inst >> 7) & 31;
  let funct3 = (inst >> 12) & 7;
  let rs1 = (inst >> 15) & 31;
  let vs2 = (inst >> 20) & 31;
  let vm = (inst >> 25) & 1;
  let funct6 = (inst >> 26) & 63;

  // Config instructions (funct3 == 7)
  if (funct3 == 7) {
    let bit31 = (inst >> 31) & 1;
    let bit30 = (inst >> 30) & 1;
    if (bit31 == 0) {
      let zimm11 = (inst >> 20) & 0x7FF;
      execVsetvl(vd, rs1, getX(rs1), zimm11);
    } else if (bit30 == 1) {
      let zimm10 = (inst >> 20) & 0x3FF;
      let uimm5 = rs1;
      execVsetvl(vd, 1, uimm5, zimm10);
    } else {
      execVsetvl(vd, rs1, getX(rs1), getX(vs2));
    }
    return;
  }

  let sewBits = vtypeVsewBits(csrVtype);
  let lmul8 = vtypeLmul8(csrVtype);
  if (sewBits == 0 || lmul8 == 0) return;

  let nregs = lmul8 <= 8 ? 1 : (lmul8 >> 3);
  incLmulStripes(<u64>nregs);
  incVecOps();

  let imm5 = signExt(rs1, 5);
  let scalarU = getX(rs1);

  // OPIVV (0), OPIVX (4), OPIVI (3)
  if (funct3 == 0 || funct3 == 4 || funct3 == 3) {
    // Fast-path relaxed-SIMD vrgather.vv for SEW=8, vl <= 16
    if (funct3 == 0 && funct6 == F6_VRGATHER && sewBits == 8 && vm == 1 && csrVstart == 0 && csrVl <= 16) {
      simdGather16(vregBase(vs2), vregBase(rs1), vregBase(vd), csrVl);
      applyTailAndMaskPolicy(vd, sewBits, lmul8, csrVl, vm);
      setVstart(0);
      return;
    }

    // Fast-path relaxed-SIMD vmerge.vvm for SEW=32, v0 mask
    if (funct3 == 0 && funct6 == F6_VMERGE && sewBits == 32 && vm == 0 && csrVstart == 0 && csrVl <= 32) {
      let mBits = load<u32>(vregBase(0));
      simdMergeI32(vs2, rs1, vd, csrVl, mBits);
      applyTailAndMaskPolicy(vd, sewBits, lmul8, csrVl, 1);
      setVstart(0);
      return;
    }

    // Narrowing instructions (VNSRL / VNCLIP): source vs2 has 2*SEW, dest vd has SEW
    if (funct6 == F6_VNSRL || funct6 == F6_VNCLIP) {
      let wideSew = sewBits * 2;
      let shiftMask = wideSew - 1;
      let maxVal: i32 = sewBits == 8 ? 127 : (sewBits == 16 ? 32767 : 0x7FFFFFFF);
      let minVal: i32 = sewBits == 8 ? -128 : (sewBits == 16 ? -32768 : <i32>0x80000000);
      for (let i: u32 = csrVstart; i < csrVl; i++) {
        if (vm == 0 && !maskBit(0, i)) { incMaskSkipped(); continue; }
        let sh: u32 = (funct3 == 3 ? <u32>rs1 : (funct3 == 4 ? scalarU : readVecElemU(rs1, i, sewBits))) & shiftMask;
        if (funct6 == F6_VNSRL) {
          let v = readVecElemU(vs2, i, wideSew);
          writeVecElem(vd, i, sewBits, v >> sh);
        } else {
          let v = readVecElemS(vs2, i, wideSew) >> <i32>sh;
          if (v > maxVal) v = maxVal;
          if (v < minVal) v = minVal;
          writeVecElem(vd, i, sewBits, <u32>v);
        }
      }
      applyTailAndMaskPolicy(vd, sewBits, lmul8, csrVl, vm);
      setVstart(0);
      return;
    }

    let isCmp = funct6 == F6_VMSEQ || funct6 == F6_VMSLTU || funct6 == F6_VMSLT || funct6 == F6_VMSLE;
    for (let i: u32 = csrVstart; i < csrVl; i++) {
      if (vm == 0 && funct6 != F6_VMERGE && !maskBit(0, i)) {
        incMaskSkipped();
        continue;
      }
      let op2u = readVecElemU(vs2, i, sewBits);
      let op2s = readVecElemS(vs2, i, sewBits);
      let op1u: u32 = funct3 == 0 ? readVecElemU(rs1, i, sewBits) : (funct3 == 4 ? sextToSew(scalarU, sewBits) : sextToSew(<u32>imm5, sewBits));
      let op1s: i32 = funct3 == 0 ? readVecElemS(rs1, i, sewBits) : (funct3 == 4 ? signExt(scalarU, sewBits) : imm5);

      if (isCmp) {
        let b = false;
        if (funct6 == F6_VMSEQ) b = op2u == op1u;
        else if (funct6 == F6_VMSLTU) b = op2u < op1u;
        else if (funct6 == F6_VMSLT) b = op2s < op1s;
        else if (funct6 == F6_VMSLE) b = op2s <= op1s;
        setMaskBit(vd, i, b);
        continue;
      }

      let out: u32 = 0;
      if (funct6 == F6_VADD) out = op2u + op1u;
      else if (funct6 == F6_VSUB) out = op2u - op1u;
      else if (funct6 == F6_VRSUB) out = op1u - op2u;
      else if (funct6 == F6_VMINU) out = op2u < op1u ? op2u : op1u;
      else if (funct6 == F6_VMIN) out = <u32>(op2s < op1s ? op2s : op1s);
      else if (funct6 == F6_VMAXU) out = op2u > op1u ? op2u : op1u;
      else if (funct6 == F6_VMAX) out = <u32>(op2s > op1s ? op2s : op1s);
      else if (funct6 == F6_VAND) out = op2u & op1u;
      else if (funct6 == F6_VOR) out = op2u | op1u;
      else if (funct6 == F6_VXOR) out = op2u ^ op1u;
      else if (funct6 == F6_VSLL) out = op2u << (op1u & (sewBits - 1));
      else if (funct6 == F6_VSRL) out = op2u >> (op1u & (sewBits - 1));
      else if (funct6 == F6_VSRA) out = <u32>(op2s >> <i32>(op1u & (sewBits - 1)));
      else if (funct6 == F6_VMERGE) {
        if (vm == 1) out = op1u;
        else out = maskBit(0, i) ? op1u : op2u;
      } else if (funct6 == F6_VRGATHER) {
        out = op1u < (VLEN_BITS * lmul8) / (8 * sewBits) ? readVecElemU(vs2, op1u, sewBits) : 0;
      } else if (funct6 == F6_VSLIDEUP) {
        out = i >= op1u ? readVecElemU(vs2, i - op1u, sewBits) : readVecElemU(vd, i, sewBits);
      } else if (funct6 == F6_VSLIDEDOWN) {
        let vlmax = computeVlmax(csrVtype);
        out = (i + op1u) < vlmax ? readVecElemU(vs2, i + op1u, sewBits) : 0;
      }
      writeVecElem(vd, i, sewBits, out);
    }

    if (!isCmp) {
      applyTailAndMaskPolicy(vd, sewBits, lmul8, csrVl, funct6 == F6_VMERGE ? 1 : vm);
    }
    setVstart(0);
    return;
  }

  // OPMVV (2) and OPMVX (6)
  if (funct3 == 2 || funct3 == 6) {
    // Reductions: vd[0] = op(vs1[0], vs2[0..vl-1])
    if (funct3 == 2 && (funct6 == F6_VREDSUM || funct6 == F6_VREDAND || funct6 == F6_VREDOR || funct6 == F6_VREDMAX)) {
      let acc = readVecElemU(rs1, 0, sewBits);
      for (let i: u32 = csrVstart; i < csrVl; i++) {
        if (vm == 0 && !maskBit(0, i)) { incMaskSkipped(); continue; }
        let v = readVecElemU(vs2, i, sewBits);
        if (funct6 == F6_VREDSUM) acc = acc + v;
        else if (funct6 == F6_VREDAND) acc = acc & v;
        else if (funct6 == F6_VREDOR) acc = acc | v;
        else if (funct6 == F6_VREDMAX) {
          let as = signExt(acc, sewBits);
          let vs = signExt(v, sewBits);
          acc = <u32>(vs > as ? vs : as);
        }
      }
      writeVecElem(vd, 0, sewBits, acc);
      applyTailAndMaskPolicy(vd, sewBits, 8, 1, 1);
      incReductions();
      setVstart(0);
      return;
    }

    // Mask population / first set bit (vcpop.m / vfirst.m)
    if (funct3 == 2 && funct6 == F6_VCPOP) {
      if (rs1 == 16) {
        let cnt: u32 = 0;
        for (let i: u32 = 0; i < csrVl; i++) {
          if ((vm == 1 || maskBit(0, i)) && maskBit(vs2, i)) cnt++;
        }
        setX(vd, cnt);
      } else if (rs1 == 17) {
        let first: i32 = -1;
        for (let i: u32 = 0; i < csrVl; i++) {
          if ((vm == 1 || maskBit(0, i)) && maskBit(vs2, i)) {
            first = <i32>i;
            break;
          }
        }
        setX(vd, <u32>first);
      }
      setVstart(0);
      return;
    }

    // Mask logical ops
    if (funct3 == 2 && (funct6 == F6_VMAND || funct6 == F6_VMOR || funct6 == F6_VMXOR)) {
      for (let i: u32 = 0; i < csrVl; i++) {
        let b2 = maskBit(vs2, i);
        let b1 = maskBit(rs1, i);
        let r = funct6 == F6_VMAND ? (b2 && b1) : (funct6 == F6_VMOR ? (b2 || b1) : (b2 != b1));
        setMaskBit(vd, i, r);
      }
      setVstart(0);
      return;
    }

    // Widening multiply (VWMUL): SEW * SEW -> 2*SEW
    if (funct6 == F6_VWMUL) {
      let wideSew = sewBits * 2;
      let wideLmul = lmul8 * 2;
      for (let i: u32 = csrVstart; i < csrVl; i++) {
        if (vm == 0 && !maskBit(0, i)) { incMaskSkipped(); continue; }
        let s2 = readVecElemS(vs2, i, sewBits);
        let s1 = funct3 == 2 ? readVecElemS(rs1, i, sewBits) : signExt(scalarU, sewBits);
        let prod: i64 = <i64>s2 * <i64>s1;
        writeVecElem(vd, i, wideSew, <u32>prod);
      }
      applyTailAndMaskPolicy(vd, wideSew, wideLmul, csrVl, vm);
      setVstart(0);
      return;
    }

    // Standard OPMVV/OPMVX arithmetic (VMUL, VMULH, VMACC, VNMSAC)
    for (let i: u32 = csrVstart; i < csrVl; i++) {
      if (vm == 0 && !maskBit(0, i)) { incMaskSkipped(); continue; }
      let s2 = readVecElemS(vs2, i, sewBits);
      let s1 = funct3 == 2 ? readVecElemS(rs1, i, sewBits) : signExt(scalarU, sewBits);
      let out: u32 = 0;
      if (funct6 == F6_VMUL) {
        out = <u32>(s2 * s1);
      } else if (funct6 == F6_VMULH) {
        let p: i64 = <i64>s2 * <i64>s1;
        out = <u32>(p >> <i64>sewBits);
      } else if (funct6 == F6_VMACC) {
        let vdVal = readVecElemS(vd, i, sewBits);
        out = <u32>(vdVal + s1 * s2);
      } else if (funct6 == F6_VNMSAC) {
        let vdVal = readVecElemS(vd, i, sewBits);
        out = <u32>(vdVal - s1 * s2);
      }
      writeVecElem(vd, i, sewBits, out);
    }
    applyTailAndMaskPolicy(vd, sewBits, lmul8, csrVl, vm);
    setVstart(0);
  }
}

export function stepRvv(): void {
  if (halted || (pc >> 2) >= PROG_WORDS) {
    setHalted(true);
    return;
  }

  let inst = load<u32>(progPtr + <usize>(pc & ((PROG_WORDS * 4) - 1)));
  let opcode = inst & 0x7F;
  let rd = (inst >> 7) & 31;
  let funct3 = (inst >> 12) & 7;
  let rs1 = (inst >> 15) & 31;
  let rs2 = (inst >> 20) & 31;
  let funct7 = (inst >> 25) & 127;
  let nextPc = pc + 4;

  incInstrs();

  if (opcode == 0x57) {
    execOpV(inst);
  } else if (opcode == 0x07) {
    execVecLoad(inst);
  } else if (opcode == 0x27) {
    execVecStore(inst);
  } else if (opcode == 0x13) {
    // OP-IMM
    let imm = signExt(inst >> 20, 12);
    let a = getX(rs1);
    if (funct3 == 0) setX(rd, <u32>(<i32>a + imm));
    else if (funct3 == 1) setX(rd, a << (rs2 & 31));
    else if (funct3 == 2) setX(rd, <i32>a < imm ? 1 : 0);
    else if (funct3 == 4) setX(rd, a ^ <u32>imm);
    else if (funct3 == 5) setX(rd, (funct7 & 0x20) != 0 ? <u32>(<i32>a >> (rs2 & 31)) : (a >> (rs2 & 31)));
    else if (funct3 == 6) setX(rd, a | <u32>imm);
    else if (funct3 == 7) setX(rd, a & <u32>imm);
  } else if (opcode == 0x33) {
    // OP
    let a = getX(rs1);
    let b = getX(rs2);
    if (funct7 == 0x01) {
      if (funct3 == 0) setX(rd, a * b);
    } else {
      if (funct3 == 0) setX(rd, funct7 == 0x20 ? (a - b) : (a + b));
      else if (funct3 == 1) setX(rd, a << (b & 31));
      else if (funct3 == 2) setX(rd, <i32>a < <i32>b ? 1 : 0);
      else if (funct3 == 4) setX(rd, a ^ b);
      else if (funct3 == 5) setX(rd, funct7 == 0x20 ? <u32>(<i32>a >> (b & 31)) : (a >> (b & 31)));
      else if (funct3 == 6) setX(rd, a | b);
      else if (funct3 == 7) setX(rd, a & b);
    }
  } else if (opcode == 0x37) {
    // LUI
    setX(rd, inst & 0xFFFFF000);
  } else if (opcode == 0x03) {
    // LOAD
    let imm = signExt(inst >> 20, 12);
    let addr = <u32>(<i32>getX(rs1) + imm);
    if (funct3 == 2) setX(rd, ramLoad32(addr));
  } else if (opcode == 0x23) {
    // STORE
    let imm = signExt(((inst >> 25) << 5) | ((inst >> 7) & 31), 12);
    let addr = <u32>(<i32>getX(rs1) + imm);
    if (funct3 == 2) ramStore32(addr, getX(rs2));
  } else if (opcode == 0x63) {
    // BRANCH
    let b12 = (inst >> 31) & 1;
    let b11 = (inst >> 7) & 1;
    let b10_5 = (inst >> 25) & 0x3F;
    let b4_1 = (inst >> 8) & 0xF;
    let off = signExt((b12 << 12) | (b11 << 11) | (b10_5 << 5) | (b4_1 << 1), 13);
    let a = getX(rs1);
    let b = getX(rs2);
    let taken = false;
    if (funct3 == 0) taken = a == b;
    else if (funct3 == 1) taken = a != b;
    else if (funct3 == 4) taken = <i32>a < <i32>b;
    else if (funct3 == 5) taken = <i32>a >= <i32>b;
    else if (funct3 == 6) taken = a < b;
    else if (funct3 == 7) taken = a >= b;
    if (taken) nextPc = <u32>(<i32>pc + off);
  } else if (opcode == 0x6F) {
    // JAL
    let b20 = (inst >> 31) & 1;
    let b10_1 = (inst >> 21) & 0x3FF;
    let b11 = (inst >> 20) & 1;
    let b19_12 = (inst >> 12) & 0xFF;
    let off = signExt((b20 << 20) | (b19_12 << 12) | (b11 << 11) | (b10_1 << 1), 21);
    setX(rd, pc + 4);
    nextPc = <u32>(<i32>pc + off);
  } else if (opcode == 0x73) {
    setHalted(true);
    return;
  }
  setPc(nextPc);
}
