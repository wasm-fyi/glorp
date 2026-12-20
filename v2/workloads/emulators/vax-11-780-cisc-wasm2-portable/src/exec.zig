const std = @import("std");
const vax = @import("vax.zig");
const spec = @import("specifier.zig");

const VaxCpu = vax.VaxCpu;
const Fault = vax.Fault;

inline fn add32Flags(cpu: *VaxCpu, a: u32, b: u32) u32 {
    const res_u64: u64 = @as(u64, a) + @as(u64, b);
    const res: u32 = @truncate(res_u64);
    const sa: i32 = @bitCast(a);
    const sb: i32 = @bitCast(b);
    const ov = @addWithOverflow(sa, sb);
    cpu.setNZVC((res & 0x8000_0000) != 0, res == 0, ov[1] != 0, res_u64 > 0xFFFF_FFFF);
    return res;
}

inline fn sub32Flags(cpu: *VaxCpu, a: u32, b: u32) u32 {
    // VAX SUB: dst = minuend - subtrahend; C = borrow (a < b unsigned)
    const res: u32 = a -% b;
    const sa: i32 = @bitCast(a);
    const sb: i32 = @bitCast(b);
    const ov = @subWithOverflow(sa, sb);
    cpu.setNZVC((res & 0x8000_0000) != 0, res == 0, ov[1] != 0, a < b);
    return res;
}

inline fn branchDisp8(cpu: *VaxCpu, cond: bool) Fault!void {
    const d: i8 = @bitCast(try cpu.fetch8());
    if (cond) {
        const d32: u32 = @bitCast(@as(i32, d));
        cpu.r[vax.REG_PC] +%= d32;
    }
}

inline fn branchDisp16(cpu: *VaxCpu, cond: bool) Fault!void {
    const d: i16 = @bitCast(try cpu.fetch16());
    if (cond) {
        const d32: u32 = @bitCast(@as(i32, d));
        cpu.r[vax.REG_PC] +%= d32;
    }
}

fn doCallFrame(cpu: *VaxCpu, arg_ptr: u32, target_addr: u32, is_calls: bool) Fault!void {
    cpu.calls_count += 1;
    const entry_mask: u16 = try cpu.read16(target_addr);
    const saved_pc = cpu.r[vax.REG_PC];
    const old_sp = cpu.r[vax.REG_SP];

    // Align SP to longword boundary
    const aligned_sp = old_sp & ~@as(u32, 3);
    const spa: u32 = (old_sp - aligned_sp) & 3;
    cpu.r[vax.REG_SP] = aligned_sp;

    // Push saved registers R11 down to R0 according to mask<11:0>
    var reg_idx: i32 = 11;
    while (reg_idx >= 0) : (reg_idx -= 1) {
        const r: u4 = @intCast(reg_idx);
        if ((entry_mask & (@as(u16, 1) << r)) != 0) {
            try cpu.push32(cpu.r[r]);
        }
    }

    try cpu.push32(saved_pc);
    try cpu.push32(cpu.r[vax.REG_FP]);
    try cpu.push32(cpu.r[vax.REG_AP]);

    const s_bit: u32 = if (is_calls) (@as(u32, 1) << 29) else 0;
    const saved_psw: u32 = cpu.psl & 0xFFE0;
    const frame_hdr: u32 = (spa << 30) | s_bit | (@as(u32, entry_mask & 0x0FFF) << 16) | saved_psw;
    try cpu.push32(frame_hdr);
    try cpu.push32(0); // Condition handler address = 0

    cpu.r[vax.REG_FP] = cpu.r[vax.REG_SP];
    cpu.r[vax.REG_AP] = arg_ptr;
    cpu.r[vax.REG_PC] = target_addr +% 2;

    // Update trap enables from mask<14:12> and clear condition codes
    var new_psl = cpu.psl & ~(vax.PSL_CC_MASK | vax.PSL_IV | vax.PSL_FU | vax.PSL_DV);
    if ((entry_mask & (1 << 14)) != 0) new_psl |= vax.PSL_IV;
    if ((entry_mask & (1 << 13)) != 0) new_psl |= vax.PSL_FU;
    if ((entry_mask & (1 << 12)) != 0) new_psl |= vax.PSL_DV;
    cpu.psl = new_psl;
}

fn doRet(cpu: *VaxCpu) Fault!void {
    cpu.ret_count += 1;
    cpu.r[vax.REG_SP] = cpu.r[vax.REG_FP] +% 4;
    const hdr = try cpu.pop32();
    cpu.r[vax.REG_AP] = try cpu.pop32();
    cpu.r[vax.REG_FP] = try cpu.pop32();
    cpu.r[vax.REG_PC] = try cpu.pop32();

    const mask: u16 = @truncate((hdr >> 16) & 0x0FFF);
    var r: u5 = 0;
    while (r <= 11) : (r += 1) {
        const ru4: u4 = @intCast(r);
        if ((mask & (@as(u16, 1) << ru4)) != 0) {
            cpu.r[ru4] = try cpu.pop32();
        }
    }

    const spa: u32 = (hdr >> 30) & 3;
    cpu.r[vax.REG_SP] +%= spa;

    cpu.psl = (cpu.psl & 0xFFFF_0000) | (hdr & 0x0000_FFFF);

    if ((hdr & (@as(u32, 1) << 29)) != 0) {
        const nargs = (try cpu.pop32()) & 0xFF;
        cpu.r[vax.REG_SP] +%= nargs *% 4;
    }
}

pub fn step(cpu: *VaxCpu) Fault!void {
    if (cpu.halted or cpu.faulted) return;
    cpu.insn_count += 1;
    const opcode = try cpu.fetch8();

    switch (opcode) {
        0x00 => {
            // HALT
            cpu.halted = true;
        },
        0x01 => {
            // NOP
        },
        0x04 => {
            // RET
            try doRet(cpu);
        },
        0x05 => {
            // RSB
            cpu.r[vax.REG_PC] = try cpu.pop32();
        },
        0x0E => {
            // INSQUE entry.ab, pred.ab
            cpu.insque_count += 1;
            const entry_loc = try spec.decodeOperand(cpu, .byte, .address);
            const pred_loc = try spec.decodeOperand(cpu, .byte, .address);
            const entry = try spec.addrOf(entry_loc);
            const pred = try spec.addrOf(pred_loc);

            const succ = try cpu.read32(pred);
            try cpu.write32(entry, succ);
            try cpu.write32(entry +% 4, pred);
            try cpu.write32(succ +% 4, entry);
            try cpu.write32(pred, entry);

            const was_only = (succ == pred);
            cpu.setNZVC(false, was_only, false, false);
        },
        0x0F => {
            // REMQUE entry.ab, addr.wl
            cpu.remque_count += 1;
            const entry_loc = try spec.decodeOperand(cpu, .byte, .address);
            const dst_loc = try spec.decodeOperand(cpu, .long, .write);
            const entry = try spec.addrOf(entry_loc);

            const succ = try cpu.read32(entry);
            const pred = try cpu.read32(entry +% 4);
            const v_flag = (entry == pred);
            if (!v_flag) {
                try cpu.write32(pred, succ);
                try cpu.write32(succ +% 4, pred);
            }
            try spec.writeOp32(cpu, dst_loc, entry);
            const is_empty = (succ == pred);
            cpu.setNZVC(false, v_flag or is_empty, v_flag, v_flag);
        },
        0x10 => {
            // BSBB displ.bb
            const d: i8 = @bitCast(try cpu.fetch8());
            try cpu.push32(cpu.r[vax.REG_PC]);
            cpu.r[vax.REG_PC] +%= @bitCast(@as(i32, d));
        },
        0x11 => try branchDisp8(cpu, true), // BRB
        0x12 => try branchDisp8(cpu, !cpu.condZ()), // BNEQ
        0x13 => try branchDisp8(cpu, cpu.condZ()), // BEQL
        0x14 => try branchDisp8(cpu, !(cpu.condN() or cpu.condZ())), // BGTR
        0x15 => try branchDisp8(cpu, cpu.condN() or cpu.condZ()), // BLEQ
        0x16 => {
            // JSB dst.ab
            const dst_loc = try spec.decodeOperand(cpu, .byte, .address);
            const dst = try spec.addrOf(dst_loc);
            try cpu.push32(cpu.r[vax.REG_PC]);
            cpu.r[vax.REG_PC] = dst;
        },
        0x17 => {
            // JMP dst.ab
            const dst_loc = try spec.decodeOperand(cpu, .byte, .address);
            cpu.r[vax.REG_PC] = try spec.addrOf(dst_loc);
        },
        0x18 => try branchDisp8(cpu, !cpu.condN()), // BGEQ
        0x19 => try branchDisp8(cpu, cpu.condN()), // BLSS
        0x1A => try branchDisp8(cpu, !(cpu.condC() or cpu.condZ())), // BGTRU
        0x1B => try branchDisp8(cpu, cpu.condC() or cpu.condZ()), // BLEQU
        0x1C => try branchDisp8(cpu, !cpu.condV()), // BVC
        0x1D => try branchDisp8(cpu, cpu.condV()), // BVS
        0x1E => try branchDisp8(cpu, !cpu.condC()), // BGEQU / BCC
        0x1F => try branchDisp8(cpu, cpu.condC()), // BLSSU / BCS

        0x28 => {
            // MOVC3 len.rw, srcaddr.ab, dstaddr.ab
            cpu.string_count += 1;
            const len_loc = try spec.decodeOperand(cpu, .word, .read);
            const src_loc = try spec.decodeOperand(cpu, .byte, .address);
            const dst_loc = try spec.decodeOperand(cpu, .byte, .address);
            const len: u32 = try spec.readOp16(cpu, len_loc);
            var src = try spec.addrOf(src_loc);
            var dst = try spec.addrOf(dst_loc);

            if (src >= dst) {
                var i: u32 = 0;
                while (i < len) : (i += 1) {
                    const b = try cpu.read8(src +% i);
                    try cpu.write8(dst +% i, b);
                }
            } else {
                var i: u32 = len;
                while (i > 0) {
                    i -= 1;
                    const b = try cpu.read8(src +% i);
                    try cpu.write8(dst +% i, b);
                }
            }
            src +%= len;
            dst +%= len;
            cpu.r[0] = 0;
            cpu.r[1] = src;
            cpu.r[2] = 0;
            cpu.r[3] = dst;
            cpu.r[4] = 0;
            cpu.r[5] = 0;
            cpu.setNZVC(false, true, false, false);
        },

        0x30 => {
            // BSBW displ.bw
            const d: i16 = @bitCast(try cpu.fetch16());
            try cpu.push32(cpu.r[vax.REG_PC]);
            cpu.r[vax.REG_PC] +%= @bitCast(@as(i32, d));
        },
        0x31 => try branchDisp16(cpu, true), // BRW

        0x3A => {
            // LOCC char.rb, len.rw, addr.ab
            cpu.string_count += 1;
            const ch_loc = try spec.decodeOperand(cpu, .byte, .read);
            const len_loc = try spec.decodeOperand(cpu, .word, .read);
            const addr_loc = try spec.decodeOperand(cpu, .byte, .address);
            const ch = try spec.readOp8(cpu, ch_loc);
            var rem: u32 = try spec.readOp16(cpu, len_loc);
            var p = try spec.addrOf(addr_loc);
            while (rem > 0) {
                const cur = try cpu.read8(p);
                if (cur == ch) break;
                p +%= 1;
                rem -= 1;
            }
            cpu.r[0] = rem;
            cpu.r[1] = p;
            cpu.setNZVC(false, rem == 0, false, false);
        },

        0x3C => {
            // MOVZWL src.rw, dst.wl
            const s_loc = try spec.decodeOperand(cpu, .word, .read);
            const d_loc = try spec.decodeOperand(cpu, .long, .write);
            const v: u32 = try spec.readOp16(cpu, s_loc);
            try spec.writeOp32(cpu, d_loc, v);
            cpu.setNZ(v, true);
        },

        // Floating-point F_floating (IEEE-754 32-bit compatible)
        0x40 => {
            // ADDF2 add.rf, sum.mf
            const a_loc = try spec.decodeOperand(cpu, .long, .read);
            const d_loc = try spec.decodeOperand(cpu, .long, .modify);
            const res = (try spec.readOpF32(cpu, d_loc)) + (try spec.readOpF32(cpu, a_loc));
            try spec.writeOpF32(cpu, d_loc, res);
            cpu.setNZVC(res < 0.0, res == 0.0, false, false);
        },
        0x41 => {
            // ADDF3 add1.rf, add2.rf, sum.wf
            const a_loc = try spec.decodeOperand(cpu, .long, .read);
            const b_loc = try spec.decodeOperand(cpu, .long, .read);
            const d_loc = try spec.decodeOperand(cpu, .long, .write);
            const res = (try spec.readOpF32(cpu, a_loc)) + (try spec.readOpF32(cpu, b_loc));
            try spec.writeOpF32(cpu, d_loc, res);
            cpu.setNZVC(res < 0.0, res == 0.0, false, false);
        },
        0x44 => {
            // MULF2 mulr.rf, prod.mf
            const a_loc = try spec.decodeOperand(cpu, .long, .read);
            const d_loc = try spec.decodeOperand(cpu, .long, .modify);
            const res = (try spec.readOpF32(cpu, d_loc)) * (try spec.readOpF32(cpu, a_loc));
            try spec.writeOpF32(cpu, d_loc, res);
            cpu.setNZVC(res < 0.0, res == 0.0, false, false);
        },
        0x45 => {
            // MULF3 mulr.rf, muld.rf, prod.wf
            const a_loc = try spec.decodeOperand(cpu, .long, .read);
            const b_loc = try spec.decodeOperand(cpu, .long, .read);
            const d_loc = try spec.decodeOperand(cpu, .long, .write);
            const res = (try spec.readOpF32(cpu, a_loc)) * (try spec.readOpF32(cpu, b_loc));
            try spec.writeOpF32(cpu, d_loc, res);
            cpu.setNZVC(res < 0.0, res == 0.0, false, false);
        },
        0x4E => {
            // CVTLF src.rl, dst.wf
            const s_loc = try spec.decodeOperand(cpu, .long, .read);
            const d_loc = try spec.decodeOperand(cpu, .long, .write);
            const si: i32 = @bitCast(try spec.readOp32(cpu, s_loc));
            const res: f32 = @floatFromInt(si);
            try spec.writeOpF32(cpu, d_loc, res);
            cpu.setNZVC(res < 0.0, res == 0.0, false, false);
        },
        0x50 => {
            // MOVF src.rf, dst.wf
            const s_loc = try spec.decodeOperand(cpu, .long, .read);
            const d_loc = try spec.decodeOperand(cpu, .long, .write);
            const res = try spec.readOpF32(cpu, s_loc);
            try spec.writeOpF32(cpu, d_loc, res);
            cpu.setNZVC(res < 0.0, res == 0.0, false, cpu.condC());
        },
        0x55 => {
            // POLYF arg.rf, degree.rw, tbladdr.ab
            cpu.poly_count += 1;
            const arg_loc = try spec.decodeOperand(cpu, .long, .read);
            const deg_loc = try spec.decodeOperand(cpu, .word, .read);
            const tbl_loc = try spec.decodeOperand(cpu, .byte, .address);
            const x = try spec.readOpF32(cpu, arg_loc);
            const deg = try spec.readOp16(cpu, deg_loc);
            var tbl = try spec.addrOf(tbl_loc);
            if (deg > 31) return Fault.ReservedOperand;

            var acc: f32 = @bitCast(try cpu.read32(tbl));
            tbl +%= 4;
            var i: u16 = 0;
            while (i < deg) : (i += 1) {
                const c: f32 = @bitCast(try cpu.read32(tbl));
                tbl +%= 4;
                acc = acc * x + c;
            }
            cpu.r[0] = @bitCast(acc);
            cpu.r[1] = 0;
            cpu.r[2] = 0;
            cpu.r[3] = tbl;
            cpu.setNZVC(acc < 0.0, acc == 0.0, false, false);
        },
        0x75 => {
            // POLYD arg.rd, degree.rw, tbladdr.ab
            cpu.poly_count += 1;
            const arg_loc = try spec.decodeOperand(cpu, .quad, .read);
            const deg_loc = try spec.decodeOperand(cpu, .word, .read);
            const tbl_loc = try spec.decodeOperand(cpu, .byte, .address);
            const x = try spec.readOpF64(cpu, arg_loc);
            const deg = try spec.readOp16(cpu, deg_loc);
            var tbl = try spec.addrOf(tbl_loc);
            if (deg > 31) return Fault.ReservedOperand;

            var acc: f64 = @bitCast(try cpu.read64(tbl));
            tbl +%= 8;
            var i: u16 = 0;
            while (i < deg) : (i += 1) {
                const c: f64 = @bitCast(try cpu.read64(tbl));
                tbl +%= 8;
                acc = acc * x + c;
            }
            const bits: u64 = @bitCast(acc);
            cpu.r[0] = @truncate(bits);
            cpu.r[1] = @truncate(bits >> 32);
            cpu.r[2] = 0;
            cpu.r[3] = tbl;
            cpu.r[4] = 0;
            cpu.r[5] = 0;
            cpu.setNZVC(acc < 0.0, acc == 0.0, false, false);
        },

        0x78 => {
            // ASHL cnt.rb, src.rl, dst.wl
            const cnt_loc = try spec.decodeOperand(cpu, .byte, .read);
            const src_loc = try spec.decodeOperand(cpu, .long, .read);
            const dst_loc = try spec.decodeOperand(cpu, .long, .write);
            const cnt: i8 = @bitCast(try spec.readOp8(cpu, cnt_loc));
            const src: u32 = try spec.readOp32(cpu, src_loc);
            var res: u32 = 0;
            if (cnt >= 32 or cnt <= -32) {
                res = if (cnt <= -32 and (src & 0x8000_0000) != 0) 0xFFFF_FFFF else 0;
            } else if (cnt > 0) {
                res = src << @intCast(cnt);
            } else if (cnt < 0) {
                const ssrc: i32 = @bitCast(src);
                res = @bitCast(ssrc >> @intCast(-cnt));
            } else {
                res = src;
            }
            try spec.writeOp32(cpu, dst_loc, res);
            cpu.setNZVC((res & 0x8000_0000) != 0, res == 0, false, false);
        },

        0x90 => {
            // MOVB src.rb, dst.wb
            const s = try spec.decodeOperand(cpu, .byte, .read);
            const d = try spec.decodeOperand(cpu, .byte, .write);
            const v = try spec.readOp8(cpu, s);
            try spec.writeOp8(cpu, d, v);
            cpu.setNZ8(v, true);
        },
        0x98 => {
            // CVTBL src.rb, dst.wl
            const s = try spec.decodeOperand(cpu, .byte, .read);
            const d = try spec.decodeOperand(cpu, .long, .write);
            const v8: i8 = @bitCast(try spec.readOp8(cpu, s));
            const v32: u32 = @bitCast(@as(i32, v8));
            try spec.writeOp32(cpu, d, v32);
            cpu.setNZ(v32, false);
        },
        0x9A => {
            // MOVZBL src.rb, dst.wl
            const s = try spec.decodeOperand(cpu, .byte, .read);
            const d = try spec.decodeOperand(cpu, .long, .write);
            const v: u32 = try spec.readOp8(cpu, s);
            try spec.writeOp32(cpu, d, v);
            cpu.setNZ(v, true);
        },
        0x9C => {
            // ROTL cnt.rb, src.rl, dst.wl
            const cnt_loc = try spec.decodeOperand(cpu, .byte, .read);
            const src_loc = try spec.decodeOperand(cpu, .long, .read);
            const dst_loc = try spec.decodeOperand(cpu, .long, .write);
            const cnt: i8 = @bitCast(try spec.readOp8(cpu, cnt_loc));
            const src = try spec.readOp32(cpu, src_loc);
            const sh: u5 = @intCast(@mod(@as(i32, cnt), 32));
            const res = std.math.rotl(u32, src, sh);
            try spec.writeOp32(cpu, dst_loc, res);
            cpu.setNZ(res, true);
        },
        0xB0 => {
            // MOVW src.rw, dst.ww
            const s = try spec.decodeOperand(cpu, .word, .read);
            const d = try spec.decodeOperand(cpu, .word, .write);
            const v = try spec.readOp16(cpu, s);
            try spec.writeOp16(cpu, d, v);
            cpu.setNZ16(v, true);
        },
        0xC0 => {
            // ADDL2 add.rl, sum.ml
            const a_loc = try spec.decodeOperand(cpu, .long, .read);
            const d_loc = try spec.decodeOperand(cpu, .long, .modify);
            const a = try spec.readOp32(cpu, a_loc);
            const d = try spec.readOp32(cpu, d_loc);
            try spec.writeOp32(cpu, d_loc, add32Flags(cpu, d, a));
        },
        0xC1 => {
            // ADDL3 add1.rl, add2.rl, sum.wl
            const a_loc = try spec.decodeOperand(cpu, .long, .read);
            const b_loc = try spec.decodeOperand(cpu, .long, .read);
            const d_loc = try spec.decodeOperand(cpu, .long, .write);
            const a = try spec.readOp32(cpu, a_loc);
            const b = try spec.readOp32(cpu, b_loc);
            try spec.writeOp32(cpu, d_loc, add32Flags(cpu, a, b));
        },
        0xC2 => {
            // SUBL2 sub.rl, dif.ml
            const s_loc = try spec.decodeOperand(cpu, .long, .read);
            const d_loc = try spec.decodeOperand(cpu, .long, .modify);
            const s = try spec.readOp32(cpu, s_loc);
            const d = try spec.readOp32(cpu, d_loc);
            try spec.writeOp32(cpu, d_loc, sub32Flags(cpu, d, s));
        },
        0xC3 => {
            // SUBL3 sub.rl, min.rl, dif.wl
            const s_loc = try spec.decodeOperand(cpu, .long, .read);
            const m_loc = try spec.decodeOperand(cpu, .long, .read);
            const d_loc = try spec.decodeOperand(cpu, .long, .write);
            const s = try spec.readOp32(cpu, s_loc);
            const m = try spec.readOp32(cpu, m_loc);
            try spec.writeOp32(cpu, d_loc, sub32Flags(cpu, m, s));
        },
        0xC4 => {
            // MULL2 mulr.rl, prod.ml
            const a_loc = try spec.decodeOperand(cpu, .long, .read);
            const d_loc = try spec.decodeOperand(cpu, .long, .modify);
            const a: i32 = @bitCast(try spec.readOp32(cpu, a_loc));
            const d: i32 = @bitCast(try spec.readOp32(cpu, d_loc));
            const prod64: i64 = @as(i64, a) * @as(i64, d);
            const res: u32 = @truncate(@as(u64, @bitCast(prod64)));
            try spec.writeOp32(cpu, d_loc, res);
            const ov = prod64 != @as(i64, @as(i32, @bitCast(res)));
            cpu.setNZVC((res & 0x8000_0000) != 0, res == 0, ov, false);
        },
        0xC5 => {
            // MULL3 mulr.rl, muld.rl, prod.wl
            const a_loc = try spec.decodeOperand(cpu, .long, .read);
            const b_loc = try spec.decodeOperand(cpu, .long, .read);
            const d_loc = try spec.decodeOperand(cpu, .long, .write);
            const a: i32 = @bitCast(try spec.readOp32(cpu, a_loc));
            const b: i32 = @bitCast(try spec.readOp32(cpu, b_loc));
            const prod64: i64 = @as(i64, a) * @as(i64, b);
            const res: u32 = @truncate(@as(u64, @bitCast(prod64)));
            try spec.writeOp32(cpu, d_loc, res);
            const ov = prod64 != @as(i64, @as(i32, @bitCast(res)));
            cpu.setNZVC((res & 0x8000_0000) != 0, res == 0, ov, false);
        },
        0xC7 => {
            // DIVL3 divr.rl, divd.rl, quo.wl
            const a_loc = try spec.decodeOperand(cpu, .long, .read);
            const b_loc = try spec.decodeOperand(cpu, .long, .read);
            const d_loc = try spec.decodeOperand(cpu, .long, .write);
            const divr: i32 = @bitCast(try spec.readOp32(cpu, a_loc));
            const divd: i32 = @bitCast(try spec.readOp32(cpu, b_loc));
            if (divr == 0) return Fault.IntegerDivideByZero;
            const q: i32 = if (divd == std.math.minInt(i32) and divr == -1) divd else @divTrunc(divd, divr);
            const res: u32 = @bitCast(q);
            try spec.writeOp32(cpu, d_loc, res);
            cpu.setNZVC(q < 0, q == 0, false, false);
        },
        0xC8 => {
            // BISL2 mask.rl, dst.ml
            const m_loc = try spec.decodeOperand(cpu, .long, .read);
            const d_loc = try spec.decodeOperand(cpu, .long, .modify);
            const res = (try spec.readOp32(cpu, d_loc)) | (try spec.readOp32(cpu, m_loc));
            try spec.writeOp32(cpu, d_loc, res);
            cpu.setNZ(res, true);
        },
        0xC9 => {
            // BISL3 mask.rl, src.rl, dst.wl
            const m_loc = try spec.decodeOperand(cpu, .long, .read);
            const s_loc = try spec.decodeOperand(cpu, .long, .read);
            const d_loc = try spec.decodeOperand(cpu, .long, .write);
            const res = (try spec.readOp32(cpu, s_loc)) | (try spec.readOp32(cpu, m_loc));
            try spec.writeOp32(cpu, d_loc, res);
            cpu.setNZ(res, true);
        },
        0xCA => {
            // BICL2 mask.rl, dst.ml
            const m_loc = try spec.decodeOperand(cpu, .long, .read);
            const d_loc = try spec.decodeOperand(cpu, .long, .modify);
            const res = (try spec.readOp32(cpu, d_loc)) & ~(try spec.readOp32(cpu, m_loc));
            try spec.writeOp32(cpu, d_loc, res);
            cpu.setNZ(res, true);
        },
        0xCC => {
            // XORL2 mask.rl, dst.ml
            const m_loc = try spec.decodeOperand(cpu, .long, .read);
            const d_loc = try spec.decodeOperand(cpu, .long, .modify);
            const res = (try spec.readOp32(cpu, d_loc)) ^ (try spec.readOp32(cpu, m_loc));
            try spec.writeOp32(cpu, d_loc, res);
            cpu.setNZ(res, true);
        },
        0xCD => {
            // XORL3 mask.rl, src.rl, dst.wl
            const m_loc = try spec.decodeOperand(cpu, .long, .read);
            const s_loc = try spec.decodeOperand(cpu, .long, .read);
            const d_loc = try spec.decodeOperand(cpu, .long, .write);
            const res = (try spec.readOp32(cpu, s_loc)) ^ (try spec.readOp32(cpu, m_loc));
            try spec.writeOp32(cpu, d_loc, res);
            cpu.setNZ(res, true);
        },
        0xCE => {
            // MNEGL src.rl, dst.wl
            const s_loc = try spec.decodeOperand(cpu, .long, .read);
            const d_loc = try spec.decodeOperand(cpu, .long, .write);
            const s = try spec.readOp32(cpu, s_loc);
            try spec.writeOp32(cpu, d_loc, sub32Flags(cpu, 0, s));
        },
        0xD0 => {
            // MOVL src.rl, dst.wl
            const s_loc = try spec.decodeOperand(cpu, .long, .read);
            const d_loc = try spec.decodeOperand(cpu, .long, .write);
            const v = try spec.readOp32(cpu, s_loc);
            try spec.writeOp32(cpu, d_loc, v);
            cpu.setNZ(v, true);
        },
        0xD1 => {
            // CMPL src1.rl, src2.rl
            const a_loc = try spec.decodeOperand(cpu, .long, .read);
            const b_loc = try spec.decodeOperand(cpu, .long, .read);
            const a = try spec.readOp32(cpu, a_loc);
            const b = try spec.readOp32(cpu, b_loc);
            const sa: i32 = @bitCast(a);
            const sb: i32 = @bitCast(b);
            cpu.setNZVC(sa < sb, sa == sb, false, a < b);
        },
        0xD3 => {
            // BITL mask.rl, src.rl
            const m_loc = try spec.decodeOperand(cpu, .long, .read);
            const s_loc = try spec.decodeOperand(cpu, .long, .read);
            const res = (try spec.readOp32(cpu, m_loc)) & (try spec.readOp32(cpu, s_loc));
            cpu.setNZ(res, true);
        },
        0xD4 => {
            // CLRL dst.wl
            const d_loc = try spec.decodeOperand(cpu, .long, .write);
            try spec.writeOp32(cpu, d_loc, 0);
            cpu.setNZ(0, true);
        },
        0xD5 => {
            // TSTL src.rl
            const s_loc = try spec.decodeOperand(cpu, .long, .read);
            const v = try spec.readOp32(cpu, s_loc);
            cpu.setNZ(v, false);
        },
        0xD6 => {
            // INCL dst.ml
            const d_loc = try spec.decodeOperand(cpu, .long, .modify);
            const d = try spec.readOp32(cpu, d_loc);
            try spec.writeOp32(cpu, d_loc, add32Flags(cpu, d, 1));
        },
        0xD7 => {
            // DECL dst.ml
            const d_loc = try spec.decodeOperand(cpu, .long, .modify);
            const d = try spec.readOp32(cpu, d_loc);
            try spec.writeOp32(cpu, d_loc, sub32Flags(cpu, d, 1));
        },
        0xDD => {
            // PUSHL src.rl
            const s_loc = try spec.decodeOperand(cpu, .long, .read);
            const v = try spec.readOp32(cpu, s_loc);
            try cpu.push32(v);
            cpu.setNZ(v, true);
        },
        0xDE => {
            // MOVAL src.al, dst.wl
            const s_loc = try spec.decodeOperand(cpu, .long, .address);
            const d_loc = try spec.decodeOperand(cpu, .long, .write);
            const a = try spec.addrOf(s_loc);
            try spec.writeOp32(cpu, d_loc, a);
            cpu.setNZ(a, true);
        },
        0xDF => {
            // PUSHAL src.al
            const s_loc = try spec.decodeOperand(cpu, .long, .address);
            const a = try spec.addrOf(s_loc);
            try cpu.push32(a);
            cpu.setNZ(a, true);
        },

        0xEA => {
            // FFS startpos.rl, size.rb, base.vb, findpos.wl
            const pos_loc = try spec.decodeOperand(cpu, .long, .read);
            const size_loc = try spec.decodeOperand(cpu, .byte, .read);
            const base_loc = try spec.decodeOperand(cpu, .byte, .address);
            const dst_loc = try spec.decodeOperand(cpu, .long, .write);
            const start: i32 = @bitCast(try spec.readOp32(cpu, pos_loc));
            const size: u8 = try spec.readOp8(cpu, size_loc);
            const base = try spec.addrOf(base_loc);

            if (size > 32) return Fault.ReservedOperand;
            var found: bool = false;
            var out_pos: u32 = @bitCast(start +% @as(i32, size));
            if (size > 0) {
                const byte_off: u32 = @bitCast(@divFloor(start, 8));
                const bit_off: u5 = @intCast(@mod(start, 8));
                const word64 = try cpu.read64(base +% byte_off);
                const field: u32 = @truncate((word64 >> bit_off) & ((@as(u64, 1) << @intCast(size)) - 1));
                if (field != 0) {
                    const tz: i32 = @ctz(field);
                    out_pos = @bitCast(start +% tz);
                    found = true;
                }
            }
            try spec.writeOp32(cpu, dst_loc, out_pos);
            cpu.setNZVC(false, !found, false, false);
        },
        0xEF => {
            // EXTZV pos.rl, size.rb, base.vb, dst.wl
            const pos_loc = try spec.decodeOperand(cpu, .long, .read);
            const size_loc = try spec.decodeOperand(cpu, .byte, .read);
            const base_loc = try spec.decodeOperand(cpu, .byte, .address);
            const dst_loc = try spec.decodeOperand(cpu, .long, .write);
            const start: i32 = @bitCast(try spec.readOp32(cpu, pos_loc));
            const size: u8 = try spec.readOp8(cpu, size_loc);
            const base = try spec.addrOf(base_loc);
            if (size > 32) return Fault.ReservedOperand;
            var res: u32 = 0;
            if (size > 0) {
                const byte_off: u32 = @bitCast(@divFloor(start, 8));
                const bit_off: u5 = @intCast(@mod(start, 8));
                const word64 = try cpu.read64(base +% byte_off);
                const mask: u64 = if (size == 32) 0xFFFF_FFFF else ((@as(u64, 1) << @intCast(size)) - 1);
                res = @truncate((word64 >> bit_off) & mask);
            }
            try spec.writeOp32(cpu, dst_loc, res);
            cpu.setNZ(res, true);
        },
        0xF0 => {
            // INSV src.rl, pos.rl, size.rb, base.vb
            const src_loc = try spec.decodeOperand(cpu, .long, .read);
            const pos_loc = try spec.decodeOperand(cpu, .long, .read);
            const size_loc = try spec.decodeOperand(cpu, .byte, .read);
            const base_loc = try spec.decodeOperand(cpu, .byte, .address);
            const src = try spec.readOp32(cpu, src_loc);
            const start: i32 = @bitCast(try spec.readOp32(cpu, pos_loc));
            const size: u8 = try spec.readOp8(cpu, size_loc);
            const base = try spec.addrOf(base_loc);
            if (size > 32) return Fault.ReservedOperand;
            if (size > 0) {
                const byte_off: u32 = @bitCast(@divFloor(start, 8));
                const bit_off: u6 = @intCast(@mod(start, 8));
                const addr = base +% byte_off;
                const old = try cpu.read64(addr);
                const mask: u64 = if (size == 32) 0xFFFF_FFFF else ((@as(u64, 1) << @intCast(size)) - 1);
                const cleared = old & ~(mask << bit_off);
                const updated = cleared | ((@as(u64, src) & mask) << bit_off);
                try cpu.write64(addr, updated);
            }
        },
        0xF2 => {
            // AOBLSS limit.rl, index.ml, displ.bb
            const lim_loc = try spec.decodeOperand(cpu, .long, .read);
            const idx_loc = try spec.decodeOperand(cpu, .long, .modify);
            const disp: i8 = @bitCast(try cpu.fetch8());
            const lim: i32 = @bitCast(try spec.readOp32(cpu, lim_loc));
            const old = try spec.readOp32(cpu, idx_loc);
            const next = old +% 1;
            try spec.writeOp32(cpu, idx_loc, next);
            const snext: i32 = @bitCast(next);
            const ov = (old == 0x7FFF_FFFF);
            cpu.setNZVC(snext < 0, snext == 0, ov, cpu.condC());
            if (snext < lim) {
                cpu.r[vax.REG_PC] +%= @bitCast(@as(i32, disp));
            }
        },
        0xF4 => {
            // SOBGEQ index.ml, displ.bb
            const idx_loc = try spec.decodeOperand(cpu, .long, .modify);
            const disp: i8 = @bitCast(try cpu.fetch8());
            const old = try spec.readOp32(cpu, idx_loc);
            const next = old -% 1;
            try spec.writeOp32(cpu, idx_loc, next);
            const snext: i32 = @bitCast(next);
            const ov = (old == 0x8000_0000);
            cpu.setNZVC(snext < 0, snext == 0, ov, cpu.condC());
            if (snext >= 0) {
                cpu.r[vax.REG_PC] +%= @bitCast(@as(i32, disp));
            }
        },
        0xF5 => {
            // SOBGTR index.ml, displ.bb
            const idx_loc = try spec.decodeOperand(cpu, .long, .modify);
            const disp: i8 = @bitCast(try cpu.fetch8());
            const old = try spec.readOp32(cpu, idx_loc);
            const next = old -% 1;
            try spec.writeOp32(cpu, idx_loc, next);
            const snext: i32 = @bitCast(next);
            const ov = (old == 0x8000_0000);
            cpu.setNZVC(snext < 0, snext == 0, ov, cpu.condC());
            if (snext > 0) {
                cpu.r[vax.REG_PC] +%= @bitCast(@as(i32, disp));
            }
        },
        0xFA => {
            // CALLG arglist.ab, dst.ab
            const arg_loc = try spec.decodeOperand(cpu, .byte, .address);
            const dst_loc = try spec.decodeOperand(cpu, .byte, .address);
            try doCallFrame(cpu, try spec.addrOf(arg_loc), try spec.addrOf(dst_loc), false);
        },
        0xFB => {
            // CALLS numarg.rl, dst.ab
            const narg_loc = try spec.decodeOperand(cpu, .long, .read);
            const dst_loc = try spec.decodeOperand(cpu, .byte, .address);
            const narg = try spec.readOp32(cpu, narg_loc);
            const dst = try spec.addrOf(dst_loc);
            try cpu.push32(narg);
            try doCallFrame(cpu, cpu.r[vax.REG_SP], dst, true);
        },
        else => return Fault.IllegalInstruction,
    }
}
