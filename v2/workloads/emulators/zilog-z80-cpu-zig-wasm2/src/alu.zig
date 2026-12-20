const cpu_mod = @import("cpu.zig");
const Z80 = cpu_mod.Z80;
const FLAG_C = cpu_mod.FLAG_C;
const FLAG_N = cpu_mod.FLAG_N;
const FLAG_PV = cpu_mod.FLAG_PV;
const FLAG_X = cpu_mod.FLAG_X;
const FLAG_H = cpu_mod.FLAG_H;
const FLAG_Y = cpu_mod.FLAG_Y;
const FLAG_Z = cpu_mod.FLAG_Z;
const FLAG_S = cpu_mod.FLAG_S;
const SZXY_TABLE = cpu_mod.SZXY_TABLE;
const SZXYP_TABLE = cpu_mod.SZXYP_TABLE;

pub fn add8(z: *Z80, val: u8, carry: u8) void {
    const a: u16 = z.a;
    const b: u16 = val;
    const c: u16 = carry;
    const res16 = a + b + c;
    const res: u8 = @truncate(res16);

    const lookup: u8 = @truncate(((a & 0x88) >> 3) | ((b & 0x88) >> 2) | ((res16 & 0x88) >> 1));
    const half_carry = ((a ^ b ^ res16) & 0x10) != 0;
    const overflow = (((a ^ res16) & (b ^ res16)) & 0x80) != 0;
    _ = lookup;

    var f: u8 = SZXY_TABLE[res];
    if (half_carry) f |= FLAG_H;
    if (overflow) f |= FLAG_PV;
    if (res16 > 0xFF) f |= FLAG_C;
    z.a = res;
    z.f = f;
}

pub fn sub8(z: *Z80, val: u8, carry: u8) void {
    const a: i16 = z.a;
    const b: i16 = val;
    const c: i16 = carry;
    const diff = a - b - c;
    const res: u8 = @truncate(@as(u16, @bitCast(diff)));

    const half_borrow = (((@as(u16, z.a) ^ @as(u16, val) ^ @as(u16, res)) & 0x10) != 0);
    const overflow = (((z.a ^ val) & (z.a ^ res)) & 0x80) != 0;

    var f: u8 = SZXY_TABLE[res] | FLAG_N;
    if (half_borrow) f |= FLAG_H;
    if (overflow) f |= FLAG_PV;
    if (diff < 0) f |= FLAG_C;
    z.a = res;
    z.f = f;
}

pub fn cp8(z: *Z80, val: u8) void {
    const a: i16 = z.a;
    const b: i16 = val;
    const diff = a - b;
    const res: u8 = @truncate(@as(u16, @bitCast(diff)));

    const half_borrow = (((@as(u16, z.a) ^ @as(u16, val) ^ @as(u16, res)) & 0x10) != 0);
    const overflow = (((z.a ^ val) & (z.a ^ res)) & 0x80) != 0;

    // On Z80 CP, X/Y flags come from the operand `val`, not the subtraction result!
    var f: u8 = (res & FLAG_S) | (val & (FLAG_Y | FLAG_X)) | FLAG_N;
    if (res == 0) f |= FLAG_Z;
    if (half_borrow) f |= FLAG_H;
    if (overflow) f |= FLAG_PV;
    if (diff < 0) f |= FLAG_C;
    z.f = f;
}

pub fn and8(z: *Z80, val: u8) void {
    z.a &= val;
    z.f = SZXYP_TABLE[z.a] | FLAG_H;
}

pub fn xor8(z: *Z80, val: u8) void {
    z.a ^= val;
    z.f = SZXYP_TABLE[z.a];
}

pub fn or8(z: *Z80, val: u8) void {
    z.a |= val;
    z.f = SZXYP_TABLE[z.a];
}

pub fn inc8(z: *Z80, val: u8) u8 {
    const res = val +% 1;
    var f: u8 = (z.f & FLAG_C) | SZXY_TABLE[res];
    if ((res & 0x0F) == 0) f |= FLAG_H;
    if (res == 0x80) f |= FLAG_PV;
    z.f = f;
    return res;
}

pub fn dec8(z: *Z80, val: u8) u8 {
    const res = val -% 1;
    var f: u8 = (z.f & FLAG_C) | SZXY_TABLE[res] | FLAG_N;
    if ((val & 0x0F) == 0) f |= FLAG_H;
    if (val == 0x80) f |= FLAG_PV;
    z.f = f;
    return res;
}

pub fn add16(z: *Z80, lhs: u16, rhs: u16) u16 {
    z.wz = lhs +% 1;
    const sum32: u32 = @as(u32, lhs) + @as(u32, rhs);
    const res: u16 = @truncate(sum32);
    const hi: u8 = @truncate(res >> 8);
    var f: u8 = (z.f & (FLAG_S | FLAG_Z | FLAG_PV)) | (hi & (FLAG_Y | FLAG_X));
    if (((lhs & 0x0FFF) + (rhs & 0x0FFF)) > 0x0FFF) f |= FLAG_H;
    if (sum32 > 0xFFFF) f |= FLAG_C;
    z.f = f;
    return res;
}

pub fn adc16(z: *Z80, lhs: u16, rhs: u16) u16 {
    z.wz = lhs +% 1;
    const c: u32 = z.f & FLAG_C;
    const sum32: u32 = @as(u32, lhs) + @as(u32, rhs) + c;
    const res: u16 = @truncate(sum32);
    const hi: u8 = @truncate(res >> 8);
    var f: u8 = hi & (FLAG_S | FLAG_Y | FLAG_X);
    if (res == 0) f |= FLAG_Z;
    if (((lhs ^ rhs ^ res) & 0x1000) != 0) f |= FLAG_H;
    if ((((lhs ^ res) & (rhs ^ res)) & 0x8000) != 0) f |= FLAG_PV;
    if (sum32 > 0xFFFF) f |= FLAG_C;
    z.f = f;
    return res;
}

pub fn sbc16(z: *Z80, lhs: u16, rhs: u16) u16 {
    z.wz = lhs +% 1;
    const c: i32 = z.f & FLAG_C;
    const diff: i32 = @as(i32, lhs) - @as(i32, rhs) - c;
    const res: u16 = @truncate(@as(u32, @bitCast(diff)));
    const hi: u8 = @truncate(res >> 8);
    var f: u8 = (hi & (FLAG_S | FLAG_Y | FLAG_X)) | FLAG_N;
    if (res == 0) f |= FLAG_Z;
    if (((lhs ^ rhs ^ res) & 0x1000) != 0) f |= FLAG_H;
    if ((((lhs ^ rhs) & (lhs ^ res)) & 0x8000) != 0) f |= FLAG_PV;
    if (diff < 0) f |= FLAG_C;
    z.f = f;
    return res;
}

/// Hardware-accurate Z80 DAA (Decimal Adjust Accumulator)
/// Handles both addition (N=0) and subtraction (N=1), setting S, Z, H, P, C, X, Y.
pub fn daa(z: *Z80) void {
    const a_orig = z.a;
    const n_flag = (z.f & FLAG_N) != 0;
    const h_flag = (z.f & FLAG_H) != 0;
    const c_flag = (z.f & FLAG_C) != 0;

    var correction: u8 = 0;
    var carry_out = c_flag;

    if (h_flag or ((a_orig & 0x0F) > 9)) {
        correction |= 0x06;
    }
    if (c_flag or (a_orig > 0x99)) {
        correction |= 0x60;
        carry_out = true;
    }

    const res: u8 = if (n_flag) a_orig -% correction else a_orig +% correction;
    const half_out = ((a_orig ^ res) & 0x10) != 0;

    var f: u8 = SZXYP_TABLE[res];
    if (n_flag) f |= FLAG_N;
    if (half_out) f |= FLAG_H;
    if (carry_out) f |= FLAG_C;

    z.a = res;
    z.f = f;
}

pub fn neg(z: *Z80) void {
    const old = z.a;
    z.a = 0;
    sub8(z, old, 0);
}

pub fn rlca(z: *Z80) void {
    const c = z.a >> 7;
    z.a = (z.a << 1) | c;
    z.f = (z.f & (FLAG_S | FLAG_Z | FLAG_PV)) | (z.a & (FLAG_Y | FLAG_X)) | c;
}

pub fn rrca(z: *Z80) void {
    const c = z.a & 1;
    z.a = (z.a >> 1) | (c << 7);
    z.f = (z.f & (FLAG_S | FLAG_Z | FLAG_PV)) | (z.a & (FLAG_Y | FLAG_X)) | c;
}

pub fn rla(z: *Z80) void {
    const old_c = z.f & FLAG_C;
    const new_c = z.a >> 7;
    z.a = (z.a << 1) | old_c;
    z.f = (z.f & (FLAG_S | FLAG_Z | FLAG_PV)) | (z.a & (FLAG_Y | FLAG_X)) | new_c;
}

pub fn rra(z: *Z80) void {
    const old_c = z.f & FLAG_C;
    const new_c = z.a & 1;
    z.a = (z.a >> 1) | (old_c << 7);
    z.f = (z.f & (FLAG_S | FLAG_Z | FLAG_PV)) | (z.a & (FLAG_Y | FLAG_X)) | new_c;
}

pub fn cpl(z: *Z80) void {
    z.a = ~z.a;
    z.f = (z.f & (FLAG_S | FLAG_Z | FLAG_PV | FLAG_C)) | (z.a & (FLAG_Y | FLAG_X)) | FLAG_H | FLAG_N;
}

pub fn scf(z: *Z80) void {
    z.f = (z.f & (FLAG_S | FLAG_Z | FLAG_PV)) | (z.a & (FLAG_Y | FLAG_X)) | FLAG_C;
}

pub fn ccf(z: *Z80) void {
    const old_c = z.f & FLAG_C;
    var f: u8 = (z.f & (FLAG_S | FLAG_Z | FLAG_PV)) | (z.a & (FLAG_Y | FLAG_X));
    if (old_c != 0) {
        f |= FLAG_H;
    } else {
        f |= FLAG_C;
    }
    z.f = f;
}

/// RLD: Rotate BCD digit left between A[3:0] and (HL)
pub fn rld(z: *Z80) void {
    const hl = z.hl();
    const m = z.read8(hl);
    const new_m = (m << 4) | (z.a & 0x0F);
    z.a = (z.a & 0xF0) | (m >> 4);
    z.write8(hl, new_m);
    z.wz = hl +% 1;
    z.f = (z.f & FLAG_C) | SZXYP_TABLE[z.a];
}

/// RRD: Rotate BCD digit right between A[3:0] and (HL)
pub fn rrd(z: *Z80) void {
    const hl = z.hl();
    const m = z.read8(hl);
    const new_m = (m >> 4) | (z.a << 4);
    z.a = (z.a & 0xF0) | (m & 0x0F);
    z.write8(hl, new_m);
    z.wz = hl +% 1;
    z.f = (z.f & FLAG_C) | SZXYP_TABLE[z.a];
}

// CB / DDCB / FDCB shift & rotate helpers
pub fn rlc(z: *Z80, val: u8) u8 {
    const c = val >> 7;
    const res = (val << 1) | c;
    z.f = SZXYP_TABLE[res] | c;
    return res;
}

pub fn rrc(z: *Z80, val: u8) u8 {
    const c = val & 1;
    const res = (val >> 1) | (c << 7);
    z.f = SZXYP_TABLE[res] | c;
    return res;
}

pub fn rl(z: *Z80, val: u8) u8 {
    const old_c = z.f & FLAG_C;
    const new_c = val >> 7;
    const res = (val << 1) | old_c;
    z.f = SZXYP_TABLE[res] | new_c;
    return res;
}

pub fn rr(z: *Z80, val: u8) u8 {
    const old_c = z.f & FLAG_C;
    const new_c = val & 1;
    const res = (val >> 1) | (old_c << 7);
    z.f = SZXYP_TABLE[res] | new_c;
    return res;
}

pub fn sla(z: *Z80, val: u8) u8 {
    const c = val >> 7;
    const res = val << 1;
    z.f = SZXYP_TABLE[res] | c;
    return res;
}

pub fn sra(z: *Z80, val: u8) u8 {
    const c = val & 1;
    const res = (val >> 1) | (val & 0x80);
    z.f = SZXYP_TABLE[res] | c;
    return res;
}

/// Undocumented Z80 SLL (SL1): shifts left and sets bit 0 to 1
pub fn sll(z: *Z80, val: u8) u8 {
    const c = val >> 7;
    const res = (val << 1) | 1;
    z.f = SZXYP_TABLE[res] | c;
    return res;
}

pub fn srl(z: *Z80, val: u8) u8 {
    const c = val & 1;
    const res = val >> 1;
    z.f = SZXYP_TABLE[res] | c;
    return res;
}

pub fn bitTest(z: *Z80, b: u3, val: u8, xy_src: u8) void {
    const masked = val & (@as(u8, 1) << b);
    var f: u8 = (z.f & FLAG_C) | FLAG_H | (xy_src & (FLAG_Y | FLAG_X));
    if (masked == 0) {
        f |= FLAG_Z | FLAG_PV;
    } else if (b == 7) {
        f |= FLAG_S;
    }
    z.f = f;
}
