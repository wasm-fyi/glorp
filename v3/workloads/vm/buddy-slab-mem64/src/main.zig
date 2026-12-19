const std = @import("std");
const buddy_mod = @import("buddy.zig");
const slab_mod = @import("slab.zig");

extern "buddy_hint" fn arena64_reset() void;
extern "buddy_hint" fn arena64_digest(pages: i32) u64;

var g_buddy: buddy_mod.BuddyAllocator = undefined;
var g_slab: slab_mod.SlabAllocator = undefined;
var g_handles: [1024]slab_mod.SlabAllocator.AllocHandle = undefined;

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

export fn benchmark() u64 {
    arena64_reset();
    g_buddy.init();
    g_slab.init();

    var rng: u64 = 0x6464_6464_b0dd_1164;
    var acc: u64 = 0xcbf29ce484222325;

    // Phase 1: Multi-order binary buddy split & coalesce stress (orders 0..16 up to 256 MiB blocks)
    const HeldBlock = struct { addr: u64, order: usize };
    var held: [64]HeldBlock = undefined;
    var held_cnt: usize = 0;

    for (0..64) |i| {
        const order: usize = (i * 5 + 3) % 15; // orders 0..14
        const addr = g_buddy.allocOrder(order) orelse return 0xdead0001;
        held[held_cnt] = .{ .addr = addr, .order = order };
        held_cnt += 1;
        acc = (acc *% 1099511628211) ^ addr ^ order;
    }

    // Free odd indices first, allocate medium orders to exercise partial coalescing, then free all
    var i: usize = 1;
    while (i < held_cnt) : (i += 2) {
        g_buddy.freeOrder(held[i].addr, held[i].order);
    }
    var mid_held: [16]HeldBlock = undefined;
    for (0..16) |j| {
        const order: usize = 4 + (j % 8);
        const addr = g_buddy.allocOrder(order) orelse return 0xdead0002;
        mid_held[j] = .{ .addr = addr, .order = order };
        acc ^= addr >> 12;
    }
    i = 0;
    while (i < held_cnt) : (i += 2) {
        g_buddy.freeOrder(held[i].addr, held[i].order);
    }
    for (mid_held) |m| {
        g_buddy.freeOrder(m.addr, m.order);
    }
    if (!g_buddy.isFullyCoalesced()) {
        return 0xdead0003;
    }

    // Phase 2: Per-size-class O(1) slab allocator backed by memory64 buddy pages
    var live: [1024]bool = @splat(false);
    for (0..1536) |step| {
        const slot = step % 1024;
        if (live[slot]) {
            const stamp = g_slab.free(&g_buddy, g_handles[slot]);
            acc = (acc *% 1099511628211) ^ stamp;
            live[slot] = false;
        }
        const sz_idx = @as(usize, @intCast(splitmix64(&rng) % slab_mod.NUM_CLASSES));
        const req_size = slab_mod.CLASS_SIZES[sz_idx] - @as(u32, @intCast(step % 7));
        const h = g_slab.alloc(&g_buddy, req_size, splitmix64(&rng)) orelse return 0xdead0004;
        g_handles[slot] = h;
        live[slot] = true;

        if (slot > 0 and live[slot - 1] and (step % 9 == 0)) {
            slab_mod.SlabAllocator.cloneObject(g_handles[slot], g_handles[slot - 1]);
        }
        acc ^= h.arena_addr ^ @as(u64, h.slab_idx);
    }

    for (0..1024) |slot| {
        if (live[slot]) {
            const stamp = g_slab.free(&g_buddy, g_handles[slot]);
            acc = (acc *% 1099511628211) ^ stamp;
            live[slot] = false;
        }
    }

    if (!g_buddy.isFullyCoalesced()) {
        return 0xdead0005;
    }

    acc ^= arena64_digest(16);
    acc ^= g_buddy.split_count ^ (g_buddy.coalesce_count << 16);
    acc ^= g_slab.fast_hits ^ (g_slab.refills << 24) ^ (g_slab.reclaimed_pages << 40);
    return acc;
}
