const std = @import("std");
const ir = @import("ir.zig");
const lowering = @import("lowering.zig");

pub const EmitBuf = struct {
    bytes: [4096]u8 = undefined,
    len: usize = 0,

    pub fn pushByte(self: *EmitBuf, b: u8) void {
        if (self.len < self.bytes.len) {
            self.bytes[self.len] = b;
            self.len += 1;
        }
    }

    pub fn writeULEB128(self: *EmitBuf, value: u64) void {
        var v = value;
        while (true) {
            const byte: u8 = @intCast(v & 0x7f);
            v >>= 7;
            if (v == 0) {
                self.pushByte(byte);
                break;
            } else {
                self.pushByte(byte | 0x80);
            }
        }
    }

    pub fn writeSLEB128(self: *EmitBuf, value: i64) void {
        var v = value;
        while (true) {
            const byte: u8 = @intCast(v & 0x7f);
            v >>= 7;
            const sign_bit = (byte & 0x40) != 0;
            if ((v == 0 and !sign_bit) or (v == -1 and sign_bit)) {
                self.pushByte(byte);
                break;
            } else {
                self.pushByte(byte | 0x80);
            }
        }
    }

    pub fn emitMemArg64(self: *EmitBuf, align_log2: u3, offset: u64) void {
        // Wasm memory64 memarg: align (u32 LEB), offset (u64 LEB)
        self.writeULEB128(@as(u64, align_log2));
        self.writeULEB128(offset);
    }

    pub fn slice(self: *const EmitBuf) []const u8 {
        return self.bytes[0..self.len];
    }
};

pub fn emitMemory64Code(prog: *const ir.KernelProgram, res: *const lowering.LoweringResult, buf: *EmitBuf) void {
    buf.len = 0;

    // Emit local address-setup instructions for live SSA nodes
    for (0..prog.insn_count) |i| {
        const insn = prog.insns[i];
        if (insn.dead or insn.elided) continue;
        switch (insn.op) {
            .const_i64 => {
                buf.pushByte(0x42); // i64.const
                buf.writeSLEB128(@bitCast(insn.imm));
                buf.pushByte(0x21); // local.set
                buf.writeULEB128(insn.id);
            },
            .add_i64, .field_addr => {
                buf.pushByte(0x20); // local.get lhs
                buf.writeULEB128(insn.lhs);
                if (insn.op == .add_i64) {
                    buf.pushByte(0x20);
                    buf.writeULEB128(insn.rhs);
                } else {
                    buf.pushByte(0x42);
                    buf.writeSLEB128(@bitCast(insn.imm));
                }
                buf.pushByte(0x7c); // i64.add
                buf.pushByte(0x21); // local.set
                buf.writeULEB128(insn.id);
            },
            .shl_i64 => {
                buf.pushByte(0x20);
                buf.writeULEB128(insn.lhs);
                buf.pushByte(0x42);
                buf.writeSLEB128(@intCast(insn.imm & 63));
                buf.pushByte(0x86); // i64.shl
                buf.pushByte(0x21);
                buf.writeULEB128(insn.id);
            },
            .mul_i64 => {
                buf.pushByte(0x20);
                buf.writeULEB128(insn.lhs);
                buf.pushByte(0x20);
                buf.writeULEB128(insn.rhs);
                buf.pushByte(0x7e); // i64.mul
                buf.pushByte(0x21);
                buf.writeULEB128(insn.id);
            },
            else => {},
        }
    }

    // Emit lowered memory64 operations with folded memarg offsets
    for (0..res.mem_op_count) |m| {
        const mop = res.mem_ops[m];
        switch (mop.kind) {
            .load_i64, .load_i32, .load_i16, .load_i8 => {
                buf.pushByte(0x20); // local.get base
                buf.writeULEB128(mop.base_ssa);
                const opcode: u8 = switch (mop.kind) {
                    .load_i64 => 0x29, // i64.load
                    .load_i32 => 0x28, // i32.load
                    .load_i16 => 0x2f, // i32.load16_u
                    .load_i8 => 0x2d, // i32.load8_u
                    else => unreachable,
                };
                buf.pushByte(opcode);
                buf.emitMemArg64(mop.align_log2, mop.memarg_offset);
                buf.pushByte(0x21); // local.set result
                buf.writeULEB128(mop.val_ssa);
            },
            .store_i64, .store_i32, .store_i16, .store_i8 => {
                buf.pushByte(0x20); // local.get base
                buf.writeULEB128(mop.base_ssa);
                buf.pushByte(0x20); // local.get val
                buf.writeULEB128(mop.val_ssa);
                const opcode: u8 = switch (mop.kind) {
                    .store_i64 => 0x37, // i64.store
                    .store_i32 => 0x36, // i32.store
                    .store_i16 => 0x3b, // i32.store16
                    .store_i8 => 0x3a, // i32.store8
                    else => unreachable,
                };
                buf.pushByte(opcode);
                buf.emitMemArg64(mop.align_log2, mop.memarg_offset);
            },
            .bounds_trap => {
                // Emit Wasm3 throw for retained dynamic bounds check
                buf.pushByte(0x20);
                buf.writeULEB128(mop.base_ssa);
                buf.pushByte(0x42);
                buf.writeSLEB128(@bitCast(prog.regions[mop.region_id].byte_size));
                buf.pushByte(0x56); // i64.ge_u
                buf.pushByte(0x04); // if
                buf.pushByte(0x40);
                buf.pushByte(0x08); // throw tag 0
                buf.pushByte(0x00);
                buf.pushByte(0x0b); // end
            },
            .memcpy_bulk => {
                buf.pushByte(0x20); // dst
                buf.writeULEB128(mop.base_ssa);
                if (mop.memarg_offset != 0) {
                    buf.pushByte(0x42);
                    buf.writeSLEB128(@bitCast(mop.memarg_offset));
                    buf.pushByte(0x7c);
                }
                buf.pushByte(0x20); // src
                buf.writeULEB128(mop.val_ssa);
                buf.pushByte(0x42);
                buf.writeSLEB128(128);
                buf.pushByte(0xfc); // bulk-memory prefix
                buf.pushByte(0x0a); // memory.copy
                buf.pushByte(0x00);
                buf.pushByte(0x00);
            },
        }
    }
    buf.pushByte(0x0b); // end
}
