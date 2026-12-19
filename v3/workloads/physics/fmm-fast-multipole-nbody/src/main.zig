const std = @import("std");
const types = @import("types.zig");
const octree_mod = @import("octree.zig");
const solver = @import("solver.zig");

const Particle = types.Particle;
const Cell = types.Cell;
const Expansion = types.Expansion;
const InteractionPair = types.InteractionPair;
const Octree = octree_mod.Octree;

const NUM_PARTICLES: usize = 6144;
const MAX_CELLS: usize = 4096;
const MAX_M2L_PAIRS: usize = 98304;
const MAX_P2P_PAIRS: usize = 49152;

// Static Memory64 arena managed by FixedBufferAllocator (reset on every call)
var arena_buf: [8 * 1024 * 1024]u8 = undefined;

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn randUnit(state: *u64) f64 {
    const u = splitmix64(state) >> 11;
    return @as(f64, @floatFromInt(u)) * (1.0 / 9007199254740992.0);
}

/// Generate a deterministic colliding twin Plummer-sphere galaxy system.
fn initTwinPlummerGalaxies(particles: []Particle) void {
    var rng: u64 = 0x464d4d5f4e424f44;
    const n = particles.len;
    const base_mass = 1.0 / @as(f64, @floatFromInt(n));

    for (particles, 0..) |*p, i| {
        const galaxy: usize = i & 1;

        // Plummer radial sampling: r = a / sqrt(u^{-2/3} - 1), clamped for compact support
        const u = 0.04 + 0.88 * randUnit(&rng);
        const u_pow = std.math.pow(f64, u, -2.0 / 3.0);
        const a_scale: f64 = if (galaxy == 0) 1.15 else 0.95;
        const r = a_scale / @sqrt(u_pow - 1.0);

        const cos_theta = 2.0 * randUnit(&rng) - 1.0;
        const sin_theta = @sqrt(@max(0.0, 1.0 - cos_theta * cos_theta));
        const phi = 2.0 * std.math.pi * randUnit(&rng);

        const lx = r * sin_theta * @cos(phi);
        const ly = r * sin_theta * @sin(phi);
        const lz = r * cos_theta;

        // Offset centers and opposite orbital impact velocities
        const ox: f64 = if (galaxy == 0) -2.8 else 2.8;
        const oy: f64 = if (galaxy == 0) -0.9 else 0.9;
        const oz: f64 = if (galaxy == 0) -0.4 else 0.4;

        const vx_bulk: f64 = if (galaxy == 0) 0.28 else -0.28;
        const vy_bulk: f64 = if (galaxy == 0) 0.14 else -0.14;

        // Swirl tangential velocity around local galaxy axis
        const swirl = 0.18 / @sqrt(r * r + a_scale * a_scale);
        const vx = vx_bulk - swirl * ly;
        const vy = vy_bulk + swirl * lx;
        const vz = 0.03 * (randUnit(&rng) - 0.5);

        p.* = .{
            .x = ox + lx,
            .y = oy + ly,
            .z = oz + lz,
            .vx = vx,
            .vy = vy,
            .vz = vz,
            .mass = base_mass * (0.75 + 0.5 * randUnit(&rng)),
            .pot = 0.0,
            .ax = 0.0,
            .ay = 0.0,
            .az = 0.0,
            .morton = 0,
            .orig_id = @intCast(i),
        };
    }
}

fn quantizeF64(val: f64, scale: f64) u64 {
    const s = val * scale;
    const rounded = if (s >= 0.0) s + 0.5 else s - 0.5;
    const qi: i64 = @intFromFloat(rounded);
    return @bitCast(qi);
}

fn hashU64(h: *std.hash.XxHash64, v: u64) void {
    var buf: [8]u8 = undefined;
    std.mem.writeInt(u64, &buf, v, .little);
    h.update(&buf);
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    const particles = alloc.alloc(Particle, NUM_PARTICLES) catch unreachable;
    const cells = alloc.alloc(Cell, MAX_CELLS) catch unreachable;
    const multipoles = alloc.alloc(Expansion, MAX_CELLS) catch unreachable;
    const locals = alloc.alloc(Expansion, MAX_CELLS) catch unreachable;
    const m2l_pairs = alloc.alloc(InteractionPair, MAX_M2L_PAIRS) catch unreachable;
    const p2p_pairs = alloc.alloc(InteractionPair, MAX_P2P_PAIRS) catch unreachable;

    initTwinPlummerGalaxies(particles);

    var tree = Octree{
        .cells = cells,
        .num_cells = 0,
        .m2l_pairs = m2l_pairs,
        .num_m2l = 0,
        .p2p_pairs = p2p_pairs,
        .num_p2p = 0,
    };

    const stats = solver.runSimulation(
        particles,
        &tree,
        multipoles,
        locals,
        2, // 2 Leapfrog steps (3 full FMM evaluations)
        0.04, // dt
        0.55, // MAC opening angle theta
        1e-3, // Plummer softening eps^2
    );

    // Re-sort particles by orig_id before hashing so output is canonical
    const IdSort = struct {
        fn less(_: void, a: Particle, b: Particle) bool {
            return a.orig_id < b.orig_id;
        }
    };
    std.sort.pdq(Particle, particles, {}, IdSort.less);

    var hasher = std.hash.XxHash64.init(0x464d4d33445f5633);
    hashU64(&hasher, stats.num_cells);
    hashU64(&hasher, @intCast(stats.num_m2l));
    hashU64(&hasher, @intCast(stats.num_p2p));
    // Verify FMM accuracy against direct O(N^2) oracle (< 1e-2 relative potential error)
    const fmm_accurate: u64 = if (stats.max_rel_pot_err < 1e-2) 1 else 0;
    hashU64(&hasher, fmm_accurate);
    hashU64(&hasher, quantizeF64(stats.total_pot_energy, 1e6));
    hashU64(&hasher, quantizeF64(stats.total_kin_energy, 1e6));

    // Hash every particle's final position, potential, and acceleration
    for (particles) |p| {
        hashU64(&hasher, quantizeF64(p.x, 1e5));
        hashU64(&hasher, quantizeF64(p.y, 1e5));
        hashU64(&hasher, quantizeF64(p.z, 1e5));
        hashU64(&hasher, quantizeF64(p.pot, 1e5));
        hashU64(&hasher, quantizeF64(p.ax, 1e4));
        hashU64(&hasher, quantizeF64(p.ay, 1e4));
        hashU64(&hasher, quantizeF64(p.az, 1e4));
    }

    return hasher.final();
}
