const std = @import("std");
const vax = @import("vax.zig");

pub const CODE_BASE: u32 = 0x0000_1000;
pub const STACK_TOP: u32 = 0x0007_8000;

pub const SORT_ARRAY_ADDR: u32 = 0x0002_0000;
pub const SORT_LEN: u32 = 64;

pub const QUEUE_HEAD_ADDR: u32 = 0x0002_2000;
pub const QUEUE_NODES_ADDR: u32 = 0x0002_2100;
pub const QUEUE_NODE_COUNT: u32 = 48;
pub const QUEUE_REMOVED_SUM_ADDR: u32 = 0x0002_2F00;

pub const POLYF_TBL_ADDR: u32 = 0x0002_4000;
pub const POLYD_TBL_ADDR: u32 = 0x0002_4040;
pub const POLYF_OUT_ADDR: u32 = 0x0002_4400;
pub const POLYD_OUT_ADDR: u32 = 0x0002_4800;
pub const POLY_SAMPLES: u32 = 64;

pub const BITFIELD_SRC_ADDR: u32 = 0x0002_6000;
pub const BITFIELD_DST_ADDR: u32 = 0x0002_6400;
pub const BITFIELD_STATS_ADDR: u32 = 0x0002_6800;

const FixupKind = enum { rel8, rel16, abs32 };

const Fixup = struct {
    patch_addr: u32,
    label_id: usize,
    kind: FixupKind,
};

const Assembler = struct {
    ram: []u8,
    pc: u32,
    labels: [64]u32,
    label_bound: [64]bool,
    fixups: [128]Fixup,
    fixup_count: usize,

    fn init(ram: []u8, base: u32) Assembler {
        return .{
            .ram = ram,
            .pc = base,
            .labels = @splat(0),
            .label_bound = @splat(false),
            .fixups = undefined,
            .fixup_count = 0,
        };
    }

    fn emit8(self: *Assembler, b: u8) void {
        self.ram[self.pc] = b;
        self.pc += 1;
    }

    fn emit16(self: *Assembler, w: u16) void {
        std.mem.writeInt(u16, self.ram[self.pc..][0..2], w, .little);
        self.pc += 2;
    }

    fn emit32(self: *Assembler, l: u32) void {
        std.mem.writeInt(u32, self.ram[self.pc..][0..4], l, .little);
        self.pc += 4;
    }

    fn bind(self: *Assembler, id: usize) void {
        self.labels[id] = self.pc;
        self.label_bound[id] = true;
    }

    fn emitBranch8(self: *Assembler, opcode: u8, label_id: usize) void {
        self.emit8(opcode);
        self.fixups[self.fixup_count] = .{
            .patch_addr = self.pc,
            .label_id = label_id,
            .kind = .rel8,
        };
        self.fixup_count += 1;
        self.emit8(0);
    }

    fn emitBranch16(self: *Assembler, opcode: u8, label_id: usize) void {
        self.emit8(opcode);
        self.fixups[self.fixup_count] = .{
            .patch_addr = self.pc,
            .label_id = label_id,
            .kind = .rel16,
        };
        self.fixup_count += 1;
        self.emit16(0);
    }

    fn emitAbsLabel(self: *Assembler, label_id: usize) void {
        self.emit8(0x9F); // @(PC)+ absolute mode
        self.fixups[self.fixup_count] = .{
            .patch_addr = self.pc,
            .label_id = label_id,
            .kind = .abs32,
        };
        self.fixup_count += 1;
        self.emit32(0);
    }

    fn finalize(self: *Assembler) void {
        for (0..self.fixup_count) |i| {
            const fx = self.fixups[i];
            if (!self.label_bound[fx.label_id]) @trap();
            const target = self.labels[fx.label_id];
            switch (fx.kind) {
                .rel8 => {
                    const diff: i32 = @as(i32, @intCast(target)) - @as(i32, @intCast(fx.patch_addr + 1));
                    if (diff < -128 or diff > 127) @trap();
                    self.ram[fx.patch_addr] = @bitCast(@as(i8, @intCast(diff)));
                },
                .rel16 => {
                    const diff: i32 = @as(i32, @intCast(target)) - @as(i32, @intCast(fx.patch_addr + 2));
                    if (diff < -32768 or diff > 32767) @trap();
                    std.mem.writeInt(i16, self.ram[fx.patch_addr..][0..2], @intCast(diff), .little);
                },
                .abs32 => {
                    std.mem.writeInt(u32, self.ram[fx.patch_addr..][0..4], target, .little);
                },
            }
        }
    }

    // Specifier emitters
    fn lit(self: *Assembler, v: u6) void {
        self.emit8(v);
    }
    fn reg(self: *Assembler, r: u4) void {
        self.emit8(0x50 | @as(u8, r));
    }
    fn regDef(self: *Assembler, r: u4) void {
        self.emit8(0x60 | @as(u8, r));
    }
    fn autoInc(self: *Assembler, r: u4) void {
        self.emit8(0x80 | @as(u8, r));
    }
    fn imm32(self: *Assembler, v: u32) void {
        self.emit8(0x8F);
        self.emit32(v);
    }
    fn imm16(self: *Assembler, v: u16) void {
        self.emit8(0x8F);
        self.emit16(v);
    }
    fn imm8(self: *Assembler, v: u8) void {
        self.emit8(0x8F);
        self.emit8(v);
    }
    fn abs(self: *Assembler, addr: u32) void {
        self.emit8(0x9F);
        self.emit32(addr);
    }
    fn disp8(self: *Assembler, r: u4, d: i8) void {
        self.emit8(0xA0 | @as(u8, r));
        self.emit8(@bitCast(d));
    }
    fn disp32(self: *Assembler, r: u4, d: i32) void {
        self.emit8(0xE0 | @as(u8, r));
        self.emit32(@bitCast(d));
    }
    fn idxAbs(self: *Assembler, idx_r: u4, addr: u32) void {
        self.emit8(0x40 | @as(u8, idx_r));
        self.abs(addr);
    }
    fn idxRegDef(self: *Assembler, idx_r: u4, base_r: u4) void {
        self.emit8(0x40 | @as(u8, idx_r));
        self.regDef(base_r);
    }
};

// Label IDs
const L_MAIN: usize = 0;
const L_QSORT: usize = 1;
const L_QSORT_DONE: usize = 2;
const L_QSORT_LOOP: usize = 3;
const L_QSORT_SKIP_SWAP: usize = 4;
const L_QSORT_L_CHECK: usize = 5;
const L_QSORT_R_CHECK: usize = 6;
const L_QSORT_BODY: usize = 7;
const L_INSQUE_LOOP: usize = 8;
const L_REMQUE_LOOP: usize = 9;
const L_REMQUE_DONE: usize = 10;
const L_SKIP_REMQUE: usize = 11;
const L_POLY_LOOP: usize = 12;
const L_BF_LOOP: usize = 13;
const L_LOCC_SUB: usize = 14;

pub fn populateGuestSystem(ram: []u8) void {
    // 1. Seed deterministic unsorted i32 array for CALLS Quicksort
    var s: u32 = 0x1178_0780;
    for (0..SORT_LEN) |i| {
        s = s *% 1664525 +% 1013904223;
        const val: i32 = @as(i32, @bitCast(s)) >> 12;
        std.mem.writeInt(i32, ram[SORT_ARRAY_ADDR + i * 4 ..][0..4], val, .little);
    }

    // 2. Initialize doubly-linked circular queue head (self-referential empty queue)
    std.mem.writeInt(u32, ram[QUEUE_HEAD_ADDR..][0..4], QUEUE_HEAD_ADDR, .little);
    std.mem.writeInt(u32, ram[QUEUE_HEAD_ADDR + 4 ..][0..4], QUEUE_HEAD_ADDR, .little);
    for (0..QUEUE_NODE_COUNT) |i| {
        const base = QUEUE_NODES_ADDR + @as(u32, @intCast(i)) * 16;
        std.mem.writeInt(u32, ram[base + 8 ..][0..4], @intCast((i * 37 + 13) ^ 0xA5), .little);
        std.mem.writeInt(u32, ram[base + 12 ..][0..4], @intCast(i), .little);
    }

    // 3. Populate POLYF (deg=5) & POLYD (deg=5) Horner coefficient tables (highest degree first)
    const polyf_coeffs = [6]f32{ 0.0083333, -0.0416667, 0.1666667, -0.5, 1.0, 1.0 };
    for (polyf_coeffs, 0..) |c, i| {
        std.mem.writeInt(u32, ram[POLYF_TBL_ADDR + i * 4 ..][0..4], @bitCast(c), .little);
    }
    const polyd_coeffs = [6]f64{ -0.0001984127, 0.0083333333, -0.1666666667, 0.5, -1.0, 1.0 };
    for (polyd_coeffs, 0..) |c, i| {
        std.mem.writeInt(u64, ram[POLYD_TBL_ADDR + i * 8 ..][0..8], @bitCast(c), .little);
    }

    // 4. Populate packet buffer for MOVC3 / INSV / EXTZV / FFS / LOCC
    for (0..256) |i| {
        ram[BITFIELD_SRC_ADDR + i] = @truncate((i * 29 + 7) & 0x7F);
    }
    ram[BITFIELD_SRC_ADDR + 199] = 0xFE; // Sentinel byte for LOCC

    // 5. Assemble VAX-11/780 Machine Code
    var a = Assembler.init(ram, CODE_BASE);

    // --- Entry Main ---
    a.bind(L_MAIN);

    // Stage A: CALLS #3, quicksort(SORT_ARRAY_ADDR, 0, SORT_LEN-1)
    a.emit8(0xDD); // PUSHL hi
    a.imm32(SORT_LEN - 1);
    a.emit8(0xDD); // PUSHL lo
    a.lit(0);
    a.emit8(0xDD); // PUSHL arr
    a.imm32(SORT_ARRAY_ADDR);
    a.emit8(0xFB); // CALLS #3, quicksort
    a.lit(3);
    a.emitAbsLabel(L_QSORT);

    // Stage B: INSQUE 48 nodes into doubly-linked queue at QUEUE_HEAD_ADDR
    // R6 = node ptr, R7 = count
    a.emit8(0xD0); // MOVL #QUEUE_NODES_ADDR, R6
    a.imm32(QUEUE_NODES_ADDR);
    a.reg(6);
    a.emit8(0xD0); // MOVL #QUEUE_NODE_COUNT, R7
    a.lit(QUEUE_NODE_COUNT);
    a.reg(7);
    a.bind(L_INSQUE_LOOP);
    a.emit8(0x0E); // INSQUE (R6), @#QUEUE_HEAD_ADDR
    a.regDef(6);
    a.abs(QUEUE_HEAD_ADDR);
    a.emit8(0xC0); // ADDL2 #16, R6
    a.lit(16);
    a.reg(6); // <-- BUG WAS HERE! ADDL2 had only 1 operand before!
    a.emit8(0xF5); // SOBGTR R7, L_INSQUE_LOOP
    a.reg(7);
    a.fixups[a.fixup_count] = .{ .patch_addr = a.pc, .label_id = L_INSQUE_LOOP, .kind = .rel8 };
    a.fixup_count += 1;
    a.emit8(0);

    // Remove every odd-indexed node using REMQUE and sum their payloads into R8
    a.emit8(0xD4); // CLRL R8
    a.reg(8);
    a.emit8(0xD0); // MOVL @#QUEUE_HEAD_ADDR, R6 (first node = head.flink)
    a.abs(QUEUE_HEAD_ADDR);
    a.reg(6);
    a.bind(L_REMQUE_LOOP);
    a.emit8(0xD1); // CMPL R6, #QUEUE_HEAD_ADDR
    a.reg(6);
    a.imm32(QUEUE_HEAD_ADDR);
    a.emitBranch8(0x13, L_REMQUE_DONE); // BEQL done
    a.emit8(0xD0); // MOVL (R6), R9 (save next = node.flink)
    a.regDef(6);
    a.reg(9);
    a.emit8(0xD3); // BITL #1, 12(R6) (test tag odd)
    a.lit(1);
    a.disp8(6, 12);
    a.emitBranch8(0x13, L_SKIP_REMQUE); // BEQL L_SKIP_REMQUE
    a.emit8(0x0F); // REMQUE (R6), R10
    a.regDef(6);
    a.reg(10);
    a.emit8(0xC0); // ADDL2 8(R10), R8
    a.disp8(10, 8);
    a.reg(8);
    a.bind(L_SKIP_REMQUE);
    a.emit8(0xD0); // MOVL R9, R6
    a.reg(9);
    a.reg(6);
    a.emitBranch8(0x11, L_REMQUE_LOOP); // BRB L_REMQUE_LOOP
    a.bind(L_REMQUE_DONE);
    a.emit8(0xD0); // MOVL R8, @#QUEUE_REMOVED_SUM_ADDR
    a.reg(8);
    a.abs(QUEUE_REMOVED_SUM_ADDR);

    // Stage C: POLYF & POLYD evaluation over 64 points x_i = i / 64.0
    a.emit8(0xD4); // CLRL R6 (index i = 0..63)
    a.reg(6);
    a.bind(L_POLY_LOOP);
    // Convert R6 -> F32 in R7, multiply by 0.015625 (1/64)
    a.emit8(0x4E); // CVTLF R6, R7
    a.reg(6);
    a.reg(7);
    a.emit8(0x45); // MULF3 #0.015625, R7, R7
    a.imm32(@bitCast(@as(f32, 1.0 / 64.0)));
    a.reg(7);
    a.reg(7);
    // POLYF R7, #5, @#POLYF_TBL_ADDR -> R0
    a.emit8(0x55);
    a.reg(7);
    a.lit(5);
    a.abs(POLYF_TBL_ADDR);
    // Store R0 into POLYF_OUT_ADDR[R6] using indexed specifier!
    a.emit8(0xD0); // MOVL R0, @#POLYF_OUT_ADDR[R6]
    a.reg(0);
    a.idxAbs(6, POLYF_OUT_ADDR);

    // POLYD: evaluate using f64 at 0.015625 * i (just load precomputed or double? Let's write f64 via CVTLF->actually we can store pre-converted or use literal; let's pass 0x3F800000... or keep f64 on RAM table)
    // Wait: we can evaluate POLYD at pre-populated f64 table or use x from R7 extended? We don't have CVTDF opcode implemented, so let's store x_f64 in RAM or write f64 in POLYD_OUT_ADDR input!
    // Let's write f64 inputs at POLYD_OUT_ADDR + 512!
    a.emit8(0x75); // POLYD @(POLYD_OUT_ADDR + 512)[R6], #5, @#POLYD_TBL_ADDR
    a.idxAbs(6, POLYD_OUT_ADDR + 512);
    a.lit(5);
    a.abs(POLYD_TBL_ADDR);
    // Store R0, R1 (64-bit result) to POLYD_OUT_ADDR + 8*R6 using MOVL with indexed [R6]
    a.emit8(0xD0); // MOVL R0, R4
    a.reg(0);
    a.reg(4);
    a.emit8(0xC1); // ADDL3 R6, R6, R5 (2*i)
    a.reg(6);
    a.reg(6);
    a.reg(5);
    a.emit8(0xD0); // MOVL R4, POLYD_OUT_ADDR[R5]
    a.reg(4);
    a.idxAbs(5, POLYD_OUT_ADDR);
    a.emit8(0xD6); // INCL R5
    a.reg(5);
    a.emit8(0xD0); // MOVL R1, POLYD_OUT_ADDR[R5]
    a.reg(1);
    a.idxAbs(5, POLYD_OUT_ADDR);

    // AOBLSS #POLY_SAMPLES, R6, L_POLY_LOOP
    a.emit8(0xF2);
    a.imm32(POLY_SAMPLES);
    a.reg(6);
    a.fixups[a.fixup_count] = .{ .patch_addr = a.pc, .label_id = L_POLY_LOOP, .kind = .rel8 };
    a.fixup_count += 1;
    a.emit8(0);

    // Stage D: MOVC3, LOCC, EXTZV, INSV, FFS
    a.emit8(0x28); // MOVC3 #256, BITFIELD_SRC_ADDR, BITFIELD_DST_ADDR
    a.imm16(256);
    a.abs(BITFIELD_SRC_ADDR);
    a.abs(BITFIELD_DST_ADDR);

    a.emit8(0x30); // BSBW L_LOCC_SUB
    a.fixups[a.fixup_count] = .{ .patch_addr = a.pc, .label_id = L_LOCC_SUB, .kind = .rel16 };
    a.fixup_count += 1;
    a.emit16(0);

    // Bitfield loop over 32 fields
    a.emit8(0xD4); // CLRL R6 (bit pos)
    a.reg(6);
    a.emit8(0xD4); // CLRL R7 (accumulator)
    a.reg(7);
    a.emit8(0xD0); // MOVL #32, R8 (counter)
    a.lit(32);
    a.reg(8);
    a.bind(L_BF_LOOP);
    a.emit8(0xEF); // EXTZV R6, #7, BITFIELD_DST_ADDR, R9
    a.reg(6);
    a.lit(7);
    a.abs(BITFIELD_DST_ADDR);
    a.reg(9);
    a.emit8(0xEA); // FFS R6, #7, BITFIELD_DST_ADDR, R10
    a.reg(6);
    a.lit(7);
    a.abs(BITFIELD_DST_ADDR);
    a.reg(10);
    a.emit8(0xC0); // ADDL2 R9, R7
    a.reg(9);
    a.reg(7);
    a.emit8(0xC0); // ADDL2 R10, R7
    a.reg(10);
    a.reg(7);
    a.emit8(0xCC); // XORL2 #0x1F, R9
    a.lit(0x1F);
    a.reg(9);
    a.emit8(0xF0); // INSV R9, R6, #7, BITFIELD_DST_ADDR
    a.reg(9);
    a.reg(6);
    a.lit(7);
    a.abs(BITFIELD_DST_ADDR);
    a.emit8(0xC0); // ADDL2 #7, R6
    a.lit(7);
    a.reg(6);
    a.emit8(0xF5); // SOBGTR R8, L_BF_LOOP
    a.reg(8);
    a.fixups[a.fixup_count] = .{ .patch_addr = a.pc, .label_id = L_BF_LOOP, .kind = .rel8 };
    a.fixup_count += 1;
    a.emit8(0);

    a.emit8(0xD0); // MOVL R7, @#BITFIELD_STATS_ADDR
    a.reg(7);
    a.abs(BITFIELD_STATS_ADDR);
    a.emit8(0x00); // HALT

    // Subroutine L_LOCC_SUB: find sentinel 0xFE via LOCC
    a.bind(L_LOCC_SUB);
    a.emit8(0x3A); // LOCC #0xFE, #256, BITFIELD_DST_ADDR
    a.imm8(0xFE);
    a.imm16(256);
    a.abs(BITFIELD_DST_ADDR);
    a.emit8(0xD0); // MOVL R0, @#(BITFIELD_STATS_ADDR + 4)
    a.reg(0);
    a.abs(BITFIELD_STATS_ADDR + 4);
    a.emit8(0x05); // RSB

    // --- Recursive CALLS Quicksort: quicksort(arr=4(AP), lo=8(AP), hi=12(AP)) ---
    // Mask saves R2..R9 = 0x03FC
    a.bind(L_QSORT);
    a.emit16(0x03FC);
    a.emit8(0xD0); // MOVL 4(AP), R2 (arr base)
    a.disp8(vax.REG_AP, 4);
    a.reg(2);
    a.emit8(0xD0); // MOVL 8(AP), R3 (lo)
    a.disp8(vax.REG_AP, 8);
    a.reg(3);
    a.emit8(0xD0); // MOVL 12(AP), R4 (hi)
    a.disp8(vax.REG_AP, 12);
    a.reg(4);
    a.emit8(0xD1); // CMPL R3, R4
    a.reg(3);
    a.reg(4);
    a.emitBranch8(0x19, L_QSORT_BODY); // BLSS L_QSORT_BODY
    a.emitBranch16(0x31, L_QSORT_DONE); // BRW L_QSORT_DONE
    a.bind(L_QSORT_BODY);

    // pivot = arr[hi] -> R5 = (R2)[R4]
    a.emit8(0xD0);
    a.idxRegDef(4, 2);
    a.reg(5);
    a.emit8(0xD0); // i = lo (R6)
    a.reg(3);
    a.reg(6);
    a.emit8(0xD0); // j = lo (R7)
    a.reg(3);
    a.reg(7);

    // loop while j < hi
    a.bind(L_QSORT_LOOP);
    a.emit8(0xD1); // CMPL R7, R4
    a.reg(7);
    a.reg(4);
    a.emitBranch8(0x18, L_QSORT_L_CHECK); // BGEQ partition_done
    // if arr[j] <= pivot
    a.emit8(0xD1); // CMPL (R2)[R7], R5
    a.idxRegDef(7, 2);
    a.reg(5);
    a.emitBranch8(0x14, L_QSORT_SKIP_SWAP); // BGTR skip swap
    // swap arr[i] and arr[j] using R8
    a.emit8(0xD0); // MOVL (R2)[R6], R8
    a.idxRegDef(6, 2);
    a.reg(8);
    a.emit8(0xD0); // MOVL (R2)[R7], (R2)[R6]
    a.idxRegDef(7, 2);
    a.idxRegDef(6, 2);
    a.emit8(0xD0); // MOVL R8, (R2)[R7]
    a.reg(8);
    a.idxRegDef(7, 2);
    a.emit8(0xD6); // INCL R6
    a.reg(6);
    a.bind(L_QSORT_SKIP_SWAP);
    a.emit8(0xD6); // INCL R7
    a.reg(7);
    a.emitBranch8(0x11, L_QSORT_LOOP); // BRB L_QSORT_LOOP

    a.bind(L_QSORT_L_CHECK);
    // swap arr[i] and arr[hi]
    a.emit8(0xD0);
    a.idxRegDef(6, 2);
    a.reg(8);
    a.emit8(0xD0);
    a.idxRegDef(4, 2);
    a.idxRegDef(6, 2);
    a.emit8(0xD0);
    a.reg(8);
    a.idxRegDef(4, 2);

    // if lo < i - 1: CALLS #3, quicksort(arr, lo, i-1)
    a.emit8(0xC3); // SUBL3 #1, R6, R9
    a.lit(1);
    a.reg(6);
    a.reg(9);
    a.emit8(0xD1); // CMPL R3, R9
    a.reg(3);
    a.reg(9);
    a.emitBranch8(0x18, L_QSORT_R_CHECK); // BGEQ skip left
    a.emit8(0xDD); // PUSHL R9
    a.reg(9);
    a.emit8(0xDD); // PUSHL R3
    a.reg(3);
    a.emit8(0xDD); // PUSHL R2
    a.reg(2);
    a.emit8(0xFB); // CALLS #3, quicksort
    a.lit(3);
    a.emitAbsLabel(L_QSORT);

    a.bind(L_QSORT_R_CHECK);
    // if i + 1 < hi: CALLS #3, quicksort(arr, i+1, hi)
    a.emit8(0xC1); // ADDL3 #1, R6, R9
    a.lit(1);
    a.reg(6);
    a.reg(9);
    a.emit8(0xD1); // CMPL R9, R4
    a.reg(9);
    a.reg(4);
    a.emitBranch8(0x18, L_QSORT_DONE); // BGEQ done
    a.emit8(0xDD); // PUSHL R4
    a.reg(4);
    a.emit8(0xDD); // PUSHL R9
    a.reg(9);
    a.emit8(0xDD); // PUSHL R2
    a.reg(2);
    a.emit8(0xFB); // CALLS #3, quicksort
    a.lit(3);
    a.emitAbsLabel(L_QSORT);

    a.bind(L_QSORT_DONE);
    a.emit8(0x04); // RET

    a.finalize();

    // Populate POLYD f64 inputs at POLYD_OUT_ADDR + 512
    for (0..POLY_SAMPLES) |i| {
        const x: f64 = @as(f64, @floatFromInt(i)) / 64.0;
        std.mem.writeInt(u64, ram[POLYD_OUT_ADDR + 512 + i * 8 ..][0..8], @bitCast(x), .little);
    }
}
