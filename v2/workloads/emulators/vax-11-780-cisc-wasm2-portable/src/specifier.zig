const vax = @import("vax.zig");
const VaxCpu = vax.VaxCpu;
const Fault = vax.Fault;

pub const OpSize = enum(u8) {
    byte = 1,
    word = 2,
    long = 4,
    quad = 8,
};

pub const OpAccess = enum {
    read,
    write,
    modify,
    address,
};

pub const OperandLoc = union(enum) {
    literal: u64,
    reg: u4,
    mem: u32,
};

/// Convert a 6-bit VAX short literal into a 32-bit IEEE float (matching VAX F_float short literal layout:
/// exponent bias 128 vs IEEE 127, 3-bit exp + 3-bit fraction).
pub fn shortLiteralToF32(lit: u8) f32 {
    const exp_bits: u32 = (lit >> 3) & 0x7;
    const frac_bits: u32 = lit & 0x7;
    // IEEE-754 single: sign=0, exp = 127 + exp_bits (since VAX 0.5..64 -> exp 127..134)
    const ieee_exp: u32 = 127 + exp_bits;
    const ieee_frac: u32 = frac_bits << 20;
    const bits: u32 = (ieee_exp << 23) | ieee_frac;
    return @bitCast(bits);
}

pub fn shortLiteralToF64(lit: u8) f64 {
    return @floatCast(shortLiteralToF32(lit));
}

/// Recursive VAX-11/780 variable-length operand specifier decoder.
/// Handles literal (0..3), indexed [Rx] (4), register (5), register deferred (6),
/// autodecrement (7), autoincrement / PC immediate (8), autoincrement deferred / PC absolute (9),
/// and byte/word/long displacement & displacement deferred (A..F), including PC-relative.
pub fn decodeOperand(cpu: *VaxCpu, size: OpSize, access: OpAccess) Fault!OperandLoc {
    return decodeOperandInner(cpu, size, access, false);
}

fn decodeOperandInner(cpu: *VaxCpu, size: OpSize, access: OpAccess, indexed_base: bool) Fault!OperandLoc {
    cpu.spec_count += 1;
    const spec = try cpu.fetch8();
    const mode: u4 = @truncate(spec >> 4);
    const reg: u4 = @truncate(spec & 0x0F);
    const sz: u32 = @intFromEnum(size);

    switch (mode) {
        0, 1, 2, 3 => {
            // Short literal (6-bit value 0..63)
            if (indexed_base or access == .write or access == .modify or access == .address) {
                return Fault.ReservedAddressing;
            }
            return .{ .literal = spec };
        },
        4 => {
            // Indexed mode: [Rx] applied to a base operand specifier
            if (indexed_base or reg == vax.REG_PC) {
                return Fault.ReservedAddressing;
            }
            cpu.indexed_spec_count += 1;
            const index_val = cpu.r[reg];
            const base_loc = try decodeOperandInner(cpu, size, access, true);
            const base_addr: u32 = switch (base_loc) {
                .mem => |a| a,
                else => return Fault.ReservedAddressing,
            };
            return .{ .mem = base_addr +% (index_val *% sz) };
        },
        5 => {
            // Register Rn
            if (indexed_base or access == .address or reg == vax.REG_PC) {
                return Fault.ReservedAddressing;
            }
            return .{ .reg = reg };
        },
        6 => {
            // Register deferred (Rn)
            return .{ .mem = cpu.r[reg] };
        },
        7 => {
            // Autodecrement -(Rn)
            if (reg == vax.REG_PC) return Fault.ReservedAddressing;
            cpu.r[reg] -%= sz;
            return .{ .mem = cpu.r[reg] };
        },
        8 => {
            // Autoincrement (Rn)+; if Rn==PC, this is Immediate mode #const
            const ea = cpu.r[reg];
            cpu.r[reg] +%= sz;
            return .{ .mem = ea };
        },
        9 => {
            // Autoincrement deferred @(Rn)+; if Rn==PC, this is Absolute mode @#addr
            const ptr_addr = cpu.r[reg];
            cpu.r[reg] +%= 4;
            const ea = try cpu.read32(ptr_addr);
            return .{ .mem = ea };
        },
        10 => {
            // Byte displacement d(Rn)
            const disp: i8 = @bitCast(try cpu.fetch8());
            const disp32: u32 = @bitCast(@as(i32, disp));
            return .{ .mem = cpu.r[reg] +% disp32 };
        },
        11 => {
            // Byte displacement deferred @d(Rn)
            const disp: i8 = @bitCast(try cpu.fetch8());
            const disp32: u32 = @bitCast(@as(i32, disp));
            const ptr = cpu.r[reg] +% disp32;
            return .{ .mem = try cpu.read32(ptr) };
        },
        12 => {
            // Word displacement d(Rn)
            const disp: i16 = @bitCast(try cpu.fetch16());
            const disp32: u32 = @bitCast(@as(i32, disp));
            return .{ .mem = cpu.r[reg] +% disp32 };
        },
        13 => {
            // Word displacement deferred @d(Rn)
            const disp: i16 = @bitCast(try cpu.fetch16());
            const disp32: u32 = @bitCast(@as(i32, disp));
            const ptr = cpu.r[reg] +% disp32;
            return .{ .mem = try cpu.read32(ptr) };
        },
        14 => {
            // Long displacement d(Rn)
            const disp = try cpu.fetch32();
            return .{ .mem = cpu.r[reg] +% disp };
        },
        15 => {
            // Long displacement deferred @d(Rn)
            const disp = try cpu.fetch32();
            const ptr = cpu.r[reg] +% disp;
            return .{ .mem = try cpu.read32(ptr) };
        },
    }
}

pub fn readOp8(cpu: *VaxCpu, loc: OperandLoc) Fault!u8 {
    return switch (loc) {
        .literal => |v| @truncate(v),
        .reg => |r| @truncate(cpu.r[r]),
        .mem => |a| try cpu.read8(a),
    };
}

pub fn readOp16(cpu: *VaxCpu, loc: OperandLoc) Fault!u16 {
    return switch (loc) {
        .literal => |v| @truncate(v),
        .reg => |r| @truncate(cpu.r[r]),
        .mem => |a| try cpu.read16(a),
    };
}

pub fn readOp32(cpu: *VaxCpu, loc: OperandLoc) Fault!u32 {
    return switch (loc) {
        .literal => |v| @truncate(v),
        .reg => |r| cpu.r[r],
        .mem => |a| try cpu.read32(a),
    };
}

pub fn readOpF32(cpu: *VaxCpu, loc: OperandLoc) Fault!f32 {
    return switch (loc) {
        .literal => |v| shortLiteralToF32(@truncate(v)),
        .reg => |r| @bitCast(cpu.r[r]),
        .mem => |a| @bitCast(try cpu.read32(a)),
    };
}

pub fn readOpF64(cpu: *VaxCpu, loc: OperandLoc) Fault!f64 {
    return switch (loc) {
        .literal => |v| shortLiteralToF64(@truncate(v)),
        .reg => |r| blk: {
            if (r >= 15) return Fault.ReservedOperand;
            const lo: u64 = cpu.r[r];
            const hi: u64 = cpu.r[r + 1];
            break :blk @bitCast(lo | (hi << 32));
        },
        .mem => |a| @bitCast(try cpu.read64(a)),
    };
}

pub fn writeOp8(cpu: *VaxCpu, loc: OperandLoc, val: u8) Fault!void {
    switch (loc) {
        .literal => return Fault.ReservedAddressing,
        .reg => |r| cpu.r[r] = (cpu.r[r] & 0xFFFF_FF00) | val,
        .mem => |a| try cpu.write8(a, val),
    }
}

pub fn writeOp16(cpu: *VaxCpu, loc: OperandLoc, val: u16) Fault!void {
    switch (loc) {
        .literal => return Fault.ReservedAddressing,
        .reg => |r| cpu.r[r] = (cpu.r[r] & 0xFFFF_0000) | val,
        .mem => |a| try cpu.write16(a, val),
    }
}

pub fn writeOp32(cpu: *VaxCpu, loc: OperandLoc, val: u32) Fault!void {
    switch (loc) {
        .literal => return Fault.ReservedAddressing,
        .reg => |r| cpu.r[r] = val,
        .mem => |a| try cpu.write32(a, val),
    }
}

pub fn writeOpF32(cpu: *VaxCpu, loc: OperandLoc, val: f32) Fault!void {
    try writeOp32(cpu, loc, @bitCast(val));
}

pub fn writeOpF64(cpu: *VaxCpu, loc: OperandLoc, val: f64) Fault!void {
    const bits: u64 = @bitCast(val);
    switch (loc) {
        .literal => return Fault.ReservedAddressing,
        .reg => |r| {
            if (r >= 15) return Fault.ReservedOperand;
            cpu.r[r] = @truncate(bits);
            cpu.r[r + 1] = @truncate(bits >> 32);
        },
        .mem => |a| try cpu.write64(a, bits),
    }
}

pub fn addrOf(loc: OperandLoc) Fault!u32 {
    return switch (loc) {
        .mem => |a| a,
        else => Fault.ReservedAddressing,
    };
}
