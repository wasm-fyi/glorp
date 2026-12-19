const std = @import("std");
const bvh_mod = @import("bvh.zig");
const cloth_mod = @import("cloth.zig");

const ClothSim = cloth_mod.ClothSim;

// 2 MiB Memory64 arena buffer reset fresh on every benchmark() invocation for 100% idempotency
var arena_buf: [2 * 1024 * 1024]u8 align(16) = undefined;

fn quantizeI64(x: f64, scale: f64) i64 {
    const s = std.math.clamp(x * scale, -1.0e15, 1.0e15);
    return @intFromFloat(@round(s));
}

fn updateU64(hasher: *std.crypto.hash.Blake3, v: u64) void {
    var buf: [8]u8 = undefined;
    std.mem.writeInt(u64, &buf, v, .little);
    hasher.update(&buf);
}

fn foldClothState(hasher: *std.crypto.hash.Blake3, sim: *const ClothSim, scenario_id: u64) void {
    updateU64(hasher, scenario_id);
    updateU64(hasher, sim.bvh_candidate_pairs);
    updateU64(hasher, sim.prox_vf_impulses);
    updateU64(hasher, sim.prox_ee_impulses);
    updateU64(hasher, sim.ccd_vf_impulses);
    updateU64(hasher, sim.ccd_ee_impulses);
    updateU64(hasher, sim.final_close_pairs);
    updateU64(hasher, @bitCast(quantizeI64(sim.kineticEnergy(), 10000.0)));

    var sum_x: f64 = 0.0;
    var sum_y: f64 = 0.0;
    var sum_z: f64 = 0.0;
    for (sim.pos, 0..) |p, idx| {
        const w: f64 = @as(f64, @floatFromInt((idx % 17) + 1)) * 0.05;
        sum_x += p.x * w;
        sum_y += p.y * w;
        sum_z += p.z * w;
    }
    updateU64(hasher, @bitCast(quantizeI64(sum_x, 100000.0)));
    updateU64(hasher, @bitCast(quantizeI64(sum_y, 100000.0)));
    updateU64(hasher, @bitCast(quantizeI64(sum_z, 100000.0)));
}

export fn benchmark() u64 {
    bvh_mod.cb_reset();

    var hasher = std.crypto.hash.Blake3.init(.{});
    var total_ccd_vf: u64 = 0;
    var total_ccd_ee: u64 = 0;

    // Scenario 1: Two-layer colliding silk curtains draping over a central sphere
    {
        var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
        var sim = ClothSim.buildGridLayers(fba.allocator(), 2, 7, 7, 0.85, 0.85, 0.055, 0) catch return 0xdead0001;
        var s: u32 = 0;
        while (s < 32) : (s += 1) {
            sim.step(0.008, 0.022, s, 0);
        }
        _ = sim.auditFinalProximity(0.022);
        total_ccd_vf += sim.ccd_vf_impulses;
        total_ccd_ee += sim.ccd_ee_impulses;
        foldClothState(&hasher, &sim, 1);
    }

    // Scenario 2: Three-layer falling folded garment stack onto undulating table
    {
        var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
        var sim = ClothSim.buildGridLayers(fba.allocator(), 3, 6, 6, 0.72, 0.72, 0.042, 1) catch return 0xdead0002;
        var s: u32 = 0;
        while (s < 34) : (s += 1) {
            sim.step(0.008, 0.020, 100 + s, 1);
        }
        _ = sim.auditFinalProximity(0.020);
        total_ccd_vf += sim.ccd_vf_impulses;
        total_ccd_ee += sim.ccd_ee_impulses;
        foldClothState(&hasher, &sim, 2);
    }

    // Scenario 3: Counter-twisting, axially-compressing self-folding cloth ribbon
    {
        var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
        var sim = ClothSim.buildGridLayers(fba.allocator(), 1, 12, 5, 1.15, 0.36, 0.04, 2) catch return 0xdead0003;
        var s: u32 = 0;
        while (s < 36) : (s += 1) {
            sim.step(0.009, 0.024, 200 + s, 2);
        }
        _ = sim.auditFinalProximity(0.024);
        total_ccd_vf += sim.ccd_vf_impulses;
        total_ccd_ee += sim.ccd_ee_impulses;
        foldClothState(&hasher, &sim, 3);
    }

    // Ensure genuine continuous VF and EE cubic CCD collisions occurred and were resolved
    if (total_ccd_vf == 0 or total_ccd_ee == 0) {
        return 0xdeadbeef00000000 | (total_ccd_vf << 16) | total_ccd_ee;
    }

    // Fold Memory 1 ($col_mem) hardware-isolated BVH & contact-bank digest
    const bank_digest = bvh_mod.cb_bank_digest();
    updateU64(&hasher, bank_digest);

    var out: [32]u8 = undefined;
    hasher.final(&out);
    const result = std.mem.readInt(u64, out[0..8], .little);

    // Reset Memory 1 bank cleanly for next invocation
    bvh_mod.cb_reset();
    return result;
}
