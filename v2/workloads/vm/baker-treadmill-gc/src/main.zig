const tm = @import("treadmill.zig");
const mut = @import("mutator.zig");

var g_gc: tm.TreadmillGC = .{};

fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

export fn benchmark() u64 {
    g_gc.init();
    var rng: u64 = 0xB4CE4_7EAD_0001;
    var h: u64 = 14695981039346656037;

    // Register 8 persistent root slots
    g_gc.num_roots = 8;

    // Initial live root graphs (trees + cyclic rings)
    var r: usize = 0;
    while (r < 4) : (r += 1) {
        g_gc.roots[r] = mut.buildTree(&g_gc, 4, &rng, 2) orelse return 0xDEAD0001;
    }
    while (r < 8) : (r += 1) {
        g_gc.roots[r] = mut.buildCyclicRing(&g_gc, 12, &rng, 2) orelse return 0xDEAD0002;
    }

    if (!g_gc.verifyInvariants()) return 0xDEAD0003;

    // Run 40 mutator churn rounds allocating ephemeral trees & cyclic garbage,
    // mutating surviving roots (triggering write barriers), and flipping treadmill.
    var round: usize = 0;
    while (round < 40) : (round += 1) {
        const slot = round % 4;

        // Allocate ephemeral tree (will become garbage on next overwrite)
        const new_tree = mut.buildTree(&g_gc, 4, &rng, 3) orelse return 0xDEAD0004;
        // Mutate a surviving root to point to new_tree -> exercises Dijkstra write barrier
        const target_root = g_gc.roots[(slot + 1) % 4];
        if (target_root != tm.NULL_REF) {
            g_gc.writeBarrier(target_root, 2, new_tree);
        }
        g_gc.roots[slot] = new_tree;

        // Allocate unrooted cyclic garbage ring (only reachable via treadmill until flip!)
        _ = mut.buildCyclicRing(&g_gc, 18, &rng, 2);

        if (!g_gc.verifyInvariants()) return 0xDEAD0005;

        // Force periodic explicit flip on every 8th round to exercise O(1) flip
        if ((round & 7) == 7) {
            g_gc.flip();
            if (!g_gc.verifyInvariants()) return 0xDEAD0006;
        }

        // Verify surviving root subtrees remain intact & hash state
        for (0..4) |ri| {
            h = fnvMix(h, mut.checksumSubtree(&g_gc, g_gc.roots[ri], 12));
        }
    }

    // Final flip + full trace verification
    g_gc.flip();
    g_gc.step(tm.MAX_CELLS);
    if (!g_gc.verifyInvariants() or g_gc.grey_count != 0) return 0xDEAD0007;

    h = fnvMix(h, g_gc.total_allocs);
    h = fnvMix(h, g_gc.total_flips);
    h = fnvMix(h, g_gc.total_scans);
    h = fnvMix(h, g_gc.total_shades);
    h = fnvMix(h, g_gc.total_reclaimed);
    h = fnvMix(h, g_gc.barrier_hits);
    h = fnvMix(h, g_gc.black_count);
    h = fnvMix(h, g_gc.free_count);
    return h;
}
