const std = @import("std");
const slab = @import("slab_alloc.zig");

const SlabAllocator = slab.SlabAllocator;

var g_alloc: SlabAllocator = .{};

const LiveSlot = struct {
    ptr: ?[*]u8 = null,
    len: usize = 0,
    seed: u64 = 0,
};

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn fillPattern(ptr: [*]u8, len: usize, seed: u64) void {
    var i: usize = 0;
    var s = seed;
    while (i < len) : (i += 1) {
        s = s *% 6364136223846793005 +% 1442695040888963407;
        ptr[i] = @truncate((s >> 32) ^ i);
    }
}

fn verifyPattern(ptr: [*]const u8, len: usize, seed: u64) bool {
    var i: usize = 0;
    var s = seed;
    while (i < len) : (i += 1) {
        s = s *% 6364136223846793005 +% 1442695040888963407;
        const expected: u8 = @truncate((s >> 32) ^ i);
        if (ptr[i] != expected) return false;
    }
    return true;
}

fn hashBytes(hasher: *std.hash.Fnv1a_64, ptr: [*]const u8, len: usize) void {
    hasher.update(ptr[0..len]);
}

fn runKnownAnswerTests(alloc: *SlabAllocator) bool {
    // 1. Test all 8 size classes + LIFO reuse
    var ptrs: [slab.NUM_CLASSES][*]u8 = undefined;
    for (slab.CLASS_SIZES, 0..) |sz, idx| {
        const p = alloc.alloc(sz) orelse return false;
        fillPattern(p, sz, 0x1000 +% idx);
        ptrs[idx] = p;
    }
    for (slab.CLASS_SIZES, 0..) |sz, idx| {
        if (!verifyPattern(ptrs[idx], sz, 0x1000 +% idx)) return false;
        alloc.free(ptrs[idx]);
    }
    // Immediate re-alloc should return the exact same slot via LIFO free-list
    for (slab.CLASS_SIZES, 0..) |sz, idx| {
        const p2 = alloc.alloc(sz) orelse return false;
        if (@intFromPtr(p2) != @intFromPtr(ptrs[idx])) return false;
        alloc.free(p2);
    }

    // 2. Test realloc progression across small classes -> large multi-page -> shrink
    var p = alloc.alloc(12) orelse return false;
    fillPattern(p, 12, 0xCAFE);
    const sizes = [_]usize{ 28, 60, 120, 250, 500, 1000, 2000, 4500, 70000, 512, 24 };
    var prev_verified_len: usize = 12;
    for (sizes) |next_sz| {
        p = alloc.realloc(p, next_sz) orelse return false;
        const check_len = @min(prev_verified_len, next_sz);
        if (!verifyPattern(p, check_len, 0xCAFE)) return false;
        fillPattern(p, next_sz, 0xCAFE);
        prev_verified_len = next_sz;
    }
    alloc.free(p);
    return alloc.stats.zero_check_failures == 0;
}

pub export fn benchmark() callconv(.c) u64 {
    g_alloc.reset();
    if (!runKnownAnswerTests(&g_alloc)) {
        return 0xDEAD_0001;
    }

    var hasher = std.hash.Fnv1a_64.init();
    var rng: u64 = 0x71A2_93B4_C5D6_E7F8;
    const base = g_alloc.baseAddr();

    const MAX_LIVE = 192;
    var live: [MAX_LIVE]LiveSlot = @splat(.{});

    // Phase 1: Burst allocations across segregated slabs to force incremental memory.grow
    var i: usize = 0;
    while (i < MAX_LIVE) : (i += 1) {
        const r = splitmix64(&rng);
        const sz: usize = switch (@as(u4, @truncate(r))) {
            0...3 => 16 + @as(usize, @truncate(r >> 8)) % 48,
            4...7 => 64 + @as(usize, @truncate(r >> 16)) % 192,
            8...11 => 256 + @as(usize, @truncate(r >> 24)) % 768,
            12...14 => 1024 + @as(usize, @truncate(r >> 32)) % 1024,
            15 => 3072 + @as(usize, @truncate(r >> 40)) % 8192,
        };
        const ptr = g_alloc.alloc(sz) orelse return 0xDEAD_0002;
        const seed = r ^ 0xA5A5_5A5A_1234_5678;
        fillPattern(ptr, sz, seed);
        live[i] = .{ .ptr = ptr, .len = sz, .seed = seed };
        const rel: u64 = @intFromPtr(ptr) - base;
        hasher.update(std.mem.asBytes(&rel));
    }

    // Phase 2: Mixed realloc + free + alloc churn across 600 operations
    var step: usize = 0;
    while (step < 600) : (step += 1) {
        const r = splitmix64(&rng);
        const idx: usize = @as(usize, @truncate(r)) % MAX_LIVE;
        const op: u2 = @truncate(r >> 12);

        if (live[idx].ptr) |p| {
            if (!verifyPattern(p, live[idx].len, live[idx].seed)) {
                return 0xDEAD_0003;
            }
            if (op == 0 or op == 1) {
                // Realloc up or down while preserving prefix
                const new_len: usize = 12 + @as(usize, @truncate(r >> 20)) % 2400;
                const np = g_alloc.realloc(p, new_len) orelse return 0xDEAD_0004;
                const keep = @min(live[idx].len, new_len);
                if (!verifyPattern(np, keep, live[idx].seed)) {
                    return 0xDEAD_0005;
                }
                const new_seed = r ^ @as(u64, step);
                fillPattern(np, new_len, new_seed);
                live[idx] = .{ .ptr = np, .len = new_len, .seed = new_seed };
                const rel: u64 = @intFromPtr(np) - base;
                hasher.update(std.mem.asBytes(&rel));
            } else {
                // Hash then free
                hashBytes(&hasher, p, @min(live[idx].len, 64));
                g_alloc.free(p);
                live[idx] = .{};
            }
        } else {
            // Allocate new object in empty slot
            const sz: usize = 16 + @as(usize, @truncate(r >> 18)) % 2048;
            const np = g_alloc.alloc(sz) orelse return 0xDEAD_0006;
            const seed = r ^ @as(u64, step);
            fillPattern(np, sz, seed);
            live[idx] = .{ .ptr = np, .len = sz, .seed = seed };
            const rel: u64 = @intFromPtr(np) - base;
            hasher.update(std.mem.asBytes(&rel));
        }
    }

    // Phase 3: Final verification & cleanup of all live slots
    for (&live) |*slot| {
        if (slot.ptr) |p| {
            if (!verifyPattern(p, slot.len, slot.seed)) {
                return 0xDEAD_0007;
            }
            hashBytes(&hasher, p, @min(slot.len, 64));
            g_alloc.free(p);
            slot.* = .{};
        }
    }

    if (g_alloc.stats.zero_check_failures != 0) {
        return 0xDEAD_0008;
    }

    const total_pages = g_alloc.stats.pages_grown + g_alloc.stats.pages_reused;
    hasher.update(std.mem.asBytes(&total_pages));
    hasher.update(std.mem.asBytes(&g_alloc.stats.zero_words_verified));
    hasher.update(std.mem.asBytes(&g_alloc.stats.slabs_created));
    hasher.update(std.mem.asBytes(&g_alloc.stats.small_allocs));
    hasher.update(std.mem.asBytes(&g_alloc.stats.small_frees));
    hasher.update(std.mem.asBytes(&g_alloc.stats.large_allocs));
    hasher.update(std.mem.asBytes(&g_alloc.stats.large_frees));
    hasher.update(std.mem.asBytes(&g_alloc.stats.realloc_in_place));
    hasher.update(std.mem.asBytes(&g_alloc.stats.realloc_moved));

    return hasher.final();
}
