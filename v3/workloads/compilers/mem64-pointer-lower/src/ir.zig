const std = @import("std");

pub const MAX_REGIONS: usize = 16;
pub const MAX_INSNS: usize = 256;
pub const INVALID_VAL: u32 = 0xffff_ffff;

pub const Width = enum(u8) {
    w8 = 1,
    w16 = 2,
    w32 = 4,
    w64 = 8,

    pub fn bytes(self: Width) u64 {
        return @intFromEnum(self);
    }

    pub fn naturalAlignLog2(self: Width) u3 {
        return switch (self) {
            .w8 => 0,
            .w16 => 1,
            .w32 => 2,
            .w64 => 3,
        };
    }
};

pub const RegionDesc = struct {
    id: u16,
    base_align_log2: u6,
    byte_size: u64,
    backing_offset: u32,
};

pub const Op = enum(u8) {
    base_ptr,
    const_i64,
    bounded_idx,
    add_i64,
    shl_i64,
    mul_i64,
    field_addr,
    bounds_check,
    load,
    store,
    memcpy_bulk,
};

pub const Insn = struct {
    id: u32 = 0,
    op: Op,
    lhs: u32 = INVALID_VAL,
    rhs: u32 = INVALID_VAL,
    imm: u64 = 0,
    min_val: u64 = 0,
    max_val: u64 = 0,
    width: Width = .w64,
    region_id: u16 = 0,
    elided: bool = false,
    dead: bool = false,
};

pub const KernelProgram = struct {
    name_tag: u32,
    regions: [MAX_REGIONS]RegionDesc = undefined,
    region_count: usize = 0,
    insns: [MAX_INSNS]Insn = undefined,
    insn_count: usize = 0,

    pub fn init(tag: u32) KernelProgram {
        return .{ .name_tag = tag };
    }

    pub fn addRegion(self: *KernelProgram, align_log2: u6, byte_size: u64, backing_offset: u32) u16 {
        const id: u16 = @intCast(self.region_count);
        self.regions[self.region_count] = .{
            .id = id,
            .base_align_log2 = align_log2,
            .byte_size = byte_size,
            .backing_offset = backing_offset,
        };
        self.region_count += 1;
        return id;
    }

    pub fn emit(self: *KernelProgram, insn: Insn) u32 {
        const id: u32 = @intCast(self.insn_count);
        var copy = insn;
        copy.id = id;
        self.insns[self.insn_count] = copy;
        self.insn_count += 1;
        return id;
    }
};

pub fn buildKernelSuite(out: []KernelProgram) usize {
    var count: usize = 0;

    // Kernel 0: B-Tree 64-bit node traversal & header + child slot update (all static bounds proven)
    {
        var p = KernelProgram.init(0xB7EE_0001);
        const r_node = p.addRegion(4, 4096, 0);
        const r_scratch = p.addRegion(3, 1024, 4096);

        const base = p.emit(.{ .op = .base_ptr, .region_id = r_node });
        const slot = p.emit(.{ .op = .bounded_idx, .min_val = 0, .max_val = 63, .imm = 11 });
        const c_hdr = p.emit(.{ .op = .const_i64, .imm = 64 });
        const p_hdr = p.emit(.{ .op = .add_i64, .lhs = base, .rhs = c_hdr });
        const p_keys = p.emit(.{ .op = .field_addr, .lhs = p_hdr, .imm = 32 }); // base + 96
        const slot_bytes = p.emit(.{ .op = .shl_i64, .lhs = slot, .imm = 4 }); // slot * 16 <= 1008
        const p_entry = p.emit(.{ .op = .add_i64, .lhs = p_keys, .rhs = slot_bytes });
        const p_val = p.emit(.{ .op = .field_addr, .lhs = p_entry, .imm = 8 }); // +8 => max 96+1008+8+8 = 1120 <= 4096

        _ = p.emit(.{ .op = .bounds_check, .lhs = p_entry, .width = .w64, .region_id = r_node });
        const k_val = p.emit(.{ .op = .load, .lhs = p_entry, .width = .w64 });
        _ = p.emit(.{ .op = .bounds_check, .lhs = p_val, .width = .w64, .region_id = r_node });
        const v_old = p.emit(.{ .op = .load, .lhs = p_val, .width = .w64 });
        const mixed = p.emit(.{ .op = .add_i64, .lhs = k_val, .rhs = v_old });
        _ = p.emit(.{ .op = .store, .lhs = p_val, .rhs = mixed, .width = .w64 });

        const sbase = p.emit(.{ .op = .base_ptr, .region_id = r_scratch });
        const sc_off = p.emit(.{ .op = .const_i64, .imm = 128 });
        const dst_blk = p.emit(.{ .op = .add_i64, .lhs = sbase, .rhs = sc_off });
        _ = p.emit(.{ .op = .bounds_check, .lhs = dst_blk, .width = .w64, .region_id = r_scratch });
        _ = p.emit(.{ .op = .memcpy_bulk, .lhs = dst_blk, .rhs = p_entry, .imm = 128 });

        out[count] = p;
        count += 1;
    }

    // Kernel 1: 2D Dense Matrix tile addressing base + ((row * 32) + col) * 8 + field_off
    {
        var p = KernelProgram.init(0xA471_0002);
        const r_mat = p.addRegion(5, 16384, 5120);
        const base = p.emit(.{ .op = .base_ptr, .region_id = r_mat });

        const row = p.emit(.{ .op = .bounded_idx, .min_val = 0, .max_val = 15, .imm = 5 });
        const col = p.emit(.{ .op = .bounded_idx, .min_val = 0, .max_val = 31, .imm = 19 });
        const c_stride = p.emit(.{ .op = .const_i64, .imm = 32 });
        const row_off = p.emit(.{ .op = .mul_i64, .lhs = row, .rhs = c_stride }); // [0, 480]
        const elem_idx = p.emit(.{ .op = .add_i64, .lhs = row_off, .rhs = col }); // [0, 511]
        const byte_off = p.emit(.{ .op = .shl_i64, .lhs = elem_idx, .imm = 4 }); // 16-byte struct [0, 8176]
        const ptr0 = p.emit(.{ .op = .add_i64, .lhs = base, .rhs = byte_off });
        const ptr_x = p.emit(.{ .op = .field_addr, .lhs = ptr0, .imm = 0 });
        const ptr_y = p.emit(.{ .op = .field_addr, .lhs = ptr0, .imm = 8 });

        _ = p.emit(.{ .op = .bounds_check, .lhs = ptr_x, .width = .w64, .region_id = r_mat });
        _ = p.emit(.{ .op = .bounds_check, .lhs = ptr_y, .width = .w64, .region_id = r_mat });
        const vx = p.emit(.{ .op = .load, .lhs = ptr_x, .width = .w64 });
        const vy = p.emit(.{ .op = .load, .lhs = ptr_y, .width = .w64 });
        const sum = p.emit(.{ .op = .add_i64, .lhs = vx, .rhs = vy });
        const ptr_next = p.emit(.{ .op = .field_addr, .lhs = ptr0, .imm = 24 });
        _ = p.emit(.{ .op = .bounds_check, .lhs = ptr_next, .width = .w64, .region_id = r_mat });
        _ = p.emit(.{ .op = .store, .lhs = ptr_next, .rhs = sum, .width = .w64 });

        out[count] = p;
        count += 1;
    }

    // Kernel 2: Mixed safe + unsafe out-of-bounds checks + 32-bit-overflowing u64 offset tests
    {
        var p = KernelProgram.init(0xE880_0003);
        const r_small = p.addRegion(3, 512, 21504);
        const base = p.emit(.{ .op = .base_ptr, .region_id = r_small });

        // Safe: 24-byte struct array, idx in [0, 15], max offset = 15*24 + 16 + 8 = 384 <= 512
        const idx_ok = p.emit(.{ .op = .bounded_idx, .min_val = 0, .max_val = 15, .imm = 7 });
        const c24 = p.emit(.{ .op = .const_i64, .imm = 24 });
        const off_ok = p.emit(.{ .op = .mul_i64, .lhs = idx_ok, .rhs = c24 });
        const p_ok = p.emit(.{ .op = .add_i64, .lhs = base, .rhs = off_ok });
        const f_ok = p.emit(.{ .op = .field_addr, .lhs = p_ok, .imm = 16 });
        _ = p.emit(.{ .op = .bounds_check, .lhs = f_ok, .width = .w64, .region_id = r_small });
        const lv = p.emit(.{ .op = .load, .lhs = f_ok, .width = .w64 });

        // Unsafe: idx in [0, 25], max offset = 25*24 + 16 + 8 = 624 > 512 -> bounds check MUST be retained!
        const idx_bad = p.emit(.{ .op = .bounded_idx, .min_val = 0, .max_val = 25, .imm = 22 });
        const off_bad = p.emit(.{ .op = .mul_i64, .lhs = idx_bad, .rhs = c24 });
        const p_bad = p.emit(.{ .op = .add_i64, .lhs = base, .rhs = off_bad });
        const f_bad = p.emit(.{ .op = .field_addr, .lhs = p_bad, .imm = 16 });
        _ = p.emit(.{ .op = .bounds_check, .lhs = f_bad, .width = .w64, .region_id = r_small });

        // Unaligned 32-bit + 16-bit accesses with chained field_addr
        const c3 = p.emit(.{ .op = .const_i64, .imm = 3 });
        const p_unaligned = p.emit(.{ .op = .add_i64, .lhs = base, .rhs = c3 });
        const p_unaligned2 = p.emit(.{ .op = .field_addr, .lhs = p_unaligned, .imm = 16 });
        _ = p.emit(.{ .op = .bounds_check, .lhs = p_unaligned2, .width = .w32, .region_id = r_small });
        const w32v = p.emit(.{ .op = .load, .lhs = p_unaligned2, .width = .w32 });
        const sum2 = p.emit(.{ .op = .add_i64, .lhs = lv, .rhs = w32v });
        const p_dst = p.emit(.{ .op = .field_addr, .lhs = base, .imm = 40 });
        _ = p.emit(.{ .op = .store, .lhs = p_dst, .rhs = sum2, .width = .w64 });

        out[count] = p;
        count += 1;
    }

    // Kernel 3: Large >4GiB virtual address-space simulation (testing u64 memarg offset > 2^32)
    {
        var p = KernelProgram.init(0x6464_0004);
        const r_huge = p.addRegion(4, 0x0000_0002_0000_1000, 22016); // 8 GiB + 4 KiB
        const base = p.emit(.{ .op = .base_ptr, .region_id = r_huge });

        const big_off = p.emit(.{ .op = .const_i64, .imm = 0x0000_0001_0000_0200 }); // 4 GiB + 512
        const idx = p.emit(.{ .op = .bounded_idx, .min_val = 2, .max_val = 65, .imm = 9 });
        const stride = p.emit(.{ .op = .shl_i64, .lhs = idx, .imm = 3 }); // align = 8
        const p1 = p.emit(.{ .op = .add_i64, .lhs = base, .rhs = big_off });
        const p2 = p.emit(.{ .op = .add_i64, .lhs = p1, .rhs = stride });
        const p3 = p.emit(.{ .op = .field_addr, .lhs = p2, .imm = 64 });

        _ = p.emit(.{ .op = .bounds_check, .lhs = p3, .width = .w64, .region_id = r_huge });
        const loaded = p.emit(.{ .op = .load, .lhs = p3, .width = .w64 });
        const c_tag = p.emit(.{ .op = .const_i64, .imm = 0x1122_3344_5566_7788 });
        const next_v = p.emit(.{ .op = .add_i64, .lhs = loaded, .rhs = c_tag });
        const p_out = p.emit(.{ .op = .field_addr, .lhs = p2, .imm = 72 });
        _ = p.emit(.{ .op = .bounds_check, .lhs = p_out, .width = .w64, .region_id = r_huge });
        _ = p.emit(.{ .op = .store, .lhs = p_out, .rhs = next_v, .width = .w64 });

        out[count] = p;
        count += 1;
    }

    // Kernel 4: Overflowing 64-bit wraparound trap test (static proof MUST refuse elision!)
    {
        var p = KernelProgram.init(0xFFFF_0005);
        const r_buf = p.addRegion(3, 1024, 22528);
        const base = p.emit(.{ .op = .base_ptr, .region_id = r_buf });
        const huge_c = p.emit(.{ .op = .const_i64, .imm = 0xffff_ffff_ffff_ff80 });
        const dyn = p.emit(.{ .op = .bounded_idx, .min_val = 0, .max_val = 256, .imm = 200 });
        const sum_off = p.emit(.{ .op = .add_i64, .lhs = huge_c, .rhs = dyn }); // wraps around 2^64!
        const ptr_w = p.emit(.{ .op = .add_i64, .lhs = base, .rhs = sum_off });
        _ = p.emit(.{ .op = .bounds_check, .lhs = ptr_w, .width = .w64, .region_id = r_buf });

        // Safe sibling access
        const p_safe = p.emit(.{ .op = .field_addr, .lhs = base, .imm = 16 });
        _ = p.emit(.{ .op = .bounds_check, .lhs = p_safe, .width = .w64, .region_id = r_buf });
        const v0 = p.emit(.{ .op = .load, .lhs = p_safe, .width = .w64 });
        const p_safe2 = p.emit(.{ .op = .field_addr, .lhs = base, .imm = 24 });
        _ = p.emit(.{ .op = .store, .lhs = p_safe2, .rhs = v0, .width = .w64 });

        out[count] = p;
        count += 1;
    }

    return count;
}
