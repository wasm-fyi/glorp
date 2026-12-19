const std = @import("std");
const grid_mod = @import("grid.zig");
const mpm = @import("mpm.zig");
const scene = @import("scene.zig");

const Grid = grid_mod.Grid;
const GridNode = grid_mod.GridNode;
const Particle = mpm.Particle;

// 16 MiB Memory64 static BSS arena for 100k+ particle pool + 48^3 APIC Eulerian grid
var arena_buf: [16 * 1024 * 1024]u8 align(16) = undefined;

fn quantizeF64(val: f64, scale: f64) u64 {
    const s = val * scale;
    const rounded = if (s >= 0.0) s + 0.5 else s - 0.5;
    const qi: i64 = @intFromFloat(rounded);
    return @bitCast(qi);
}

fn quantizeF32(val: f32, scale: f32) u32 {
    const s = val * scale;
    const rounded = if (s >= 0.0) s + 0.5 else s - 0.5;
    const qi: i32 = @intFromFloat(rounded);
    return @bitCast(qi);
}

fn hashU64(h: *std.hash.XxHash64, v: u64) void {
    var buf: [8]u8 = undefined;
    std.mem.writeInt(u64, &buf, v, .little);
    h.update(&buf);
}

fn hashU32(h: *std.hash.XxHash64, v: u32) void {
    var buf: [4]u8 = undefined;
    std.mem.writeInt(u32, &buf, v, .little);
    h.update(&buf);
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    const pool = alloc.alloc(Particle, scene.POOL_CAPACITY) catch unreachable;
    const grid_nodes = alloc.alloc(GridNode, grid_mod.GRID_SIZE) catch unreachable;
    var grid = Grid{ .nodes = grid_nodes };

    const particles = scene.initMultiMaterialScene(pool);

    var hasher = std.hash.XxHash64.init(0x4d4c534d504d5f33);
    hashU64(&hasher, @intCast(particles.len));

    // Run 4 MLS-MPM substeps across 102,400 elastoplastic 3D particles
    const dt: f32 = 3.5e-4;
    for (0..4) |_| {
        const stats = mpm.substep(particles, &grid, dt);
        hashU64(&hasher, stats.active_grid_nodes);
        hashU64(&hasher, quantizeF64(stats.kinetic_energy, 1e4));
        hashU64(&hasher, quantizeF64(stats.mean_jp, 1e6));
    }

    // Digest strided particle continuum state (positions, velocities, plastic Jp, deformation trace)
    var i: usize = 0;
    while (i < particles.len) : (i += 16) {
        const p = particles[i];
        hashU32(&hasher, quantizeF32(p.x.x, 1e5));
        hashU32(&hasher, quantizeF32(p.x.y, 1e5));
        hashU32(&hasher, quantizeF32(p.x.z, 1e5));
        hashU32(&hasher, quantizeF32(p.v.x, 1e4));
        hashU32(&hasher, quantizeF32(p.v.y, 1e4));
        hashU32(&hasher, quantizeF32(p.v.z, 1e4));
        hashU32(&hasher, quantizeF32(p.jp, 1e5));
        const f_trace = p.f.m[0] + p.f.m[4] + p.f.m[8];
        hashU32(&hasher, quantizeF32(f_trace, 1e5));
    }

    return hasher.final();
}
