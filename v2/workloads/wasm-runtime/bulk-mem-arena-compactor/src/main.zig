const std = @import("std");
const arena_mod = @import("arena.zig");
const ArenaHeap = arena_mod.ArenaHeap;
const NULL_HANDLE = arena_mod.NULL_HANDLE;

var g_heap: ArenaHeap = undefined;

fn fnv1a64(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

fn runOverlappingSlideKAT() bool {
    g_heap.reset();
    var hlist: [6]u32 = undefined;
    const sizes = [6]u32{ 24, 16, 48, 32, 128, 64 };
    for (0..6) |i| {
        const h = g_heap.allocFilled(sizes[i], @intCast(i + 1), 0x1111_0000 + i) orelse return false;
        hlist[i] = h;
    }
    // Pin only indices 0, 2, 4, 5 (dropping 1 [16B] and 3 [32B] -> overlapping shift on block 4!)
    _ = g_heap.addRoot(hlist[0]);
    _ = g_heap.addRoot(hlist[2]);
    _ = g_heap.addRoot(hlist[4]);
    _ = g_heap.addRoot(hlist[5]);

    const old_bump = g_heap.bump;
    g_heap.markAndCompact();
    if (!g_heap.verifyIntegrity()) return false;
    if (g_heap.bump >= old_bump) return false;
    // Freed handles 1 and 3 must now return null on dereference (ABA generation bumped)
    if (g_heap.getSlice(hlist[1]) != null) return false;
    if (g_heap.getSlice(hlist[3]) != null) return false;
    // Surviving handles must still resolve seamlessly after relocation
    if (g_heap.getSlice(hlist[4]) == null) return false;
    return true;
}

fn runGraphCompactionStress(h_in: u64) ?u64 {
    g_heap.reset();
    var h = h_in;

    // Create 32 root tree slots
    for (0..32) |_| {
        if (!g_heap.addRoot(NULL_HANDLE)) return null;
    }

    var rng: u64 = 0xDEADBEEF_CAFE1234;
    for (0..360) |step| {
        rng +%= 0x9e3779b97f4a7c15;
        var z = rng;
        z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
        z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
        z = z ^ (z >> 31);

        const sz: u32 = 128 + @as(u32, @intCast(z % 1600));
        const root_slot: usize = @intCast(step % 32);

        const parent_h = g_heap.allocFilled(sz, @intCast((step % 15) + 1), z) orelse return null;
        // Build 2-level subtree under parent
        const c1 = g_heap.allocFilled(96 + @as(u32, @intCast((z >> 16) % 320)), 101, z ^ 0xA5A5) orelse return null;
        const c2 = g_heap.allocFilled(64 + @as(u32, @intCast((z >> 24) % 256)), 102, z ^ 0x5A5A) orelse return null;
        _ = g_heap.linkChild(parent_h, c1);
        _ = g_heap.linkChild(parent_h, c2);

        // Overwrite old root slot every step -> creates garbage & fragmentation continuously
        g_heap.setRoot(root_slot, parent_h);

        // Periodic explicit compaction + full payload Wyhash verification
        if ((step % 45) == 44) {
            g_heap.markAndCompact();
            if (!g_heap.verifyIntegrity()) return null;
        }
    }

    g_heap.markAndCompact();
    if (!g_heap.verifyIntegrity()) return null;

    // Hash surviving root graph payloads + compaction telemetry
    for (0..32) |r| {
        const rh = g_heap.roots[r];
        if (g_heap.getSlice(rh)) |bytes| {
            h = fnv1a64(h, std.hash.Wyhash.hash(0, bytes));
        }
    }
    h = fnv1a64(h, g_heap.bump);
    h = fnv1a64(h, g_heap.stats.compactions);
    h = fnv1a64(h, g_heap.stats.objects_relocated);
    h = fnv1a64(h, g_heap.stats.bytes_copied);
    h = fnv1a64(h, g_heap.stats.bytes_poisoned);
    h = fnv1a64(h, g_heap.stats.objects_freed);
    return h;
}

export fn benchmark() u64 {
    if (!runOverlappingSlideKAT()) return 0xDEAD0001;
    var h: u64 = 14695981039346656037;
    h = runGraphCompactionStress(h) orelse return 0xDEAD0002;
    return h;
}
