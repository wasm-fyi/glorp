const std = @import("std");
const sph = @import("sph.zig");
const mesher = @import("mesher.zig");

var g_arena_buf: [4 * 1024 * 1024]u8 = undefined;

fn mix64(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

fn runSimulation() !u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();

    var sys = try sph.SphSystem.init(alloc);

    var acc: u64 = 14695981039346656037;

    // Step 1..8: droplets approach and begin coalescing; extract watertight MC surface #1
    for (0..8) |_| {
        sys.step(0.012);
    }
    {
        var scratch_fba = std.heap.FixedBufferAllocator.init(try alloc.alloc(u8, 2 * 1024 * 1024));
        const salloc = scratch_fba.allocator();
        const field = try mesher.buildColorField(salloc, &sys);
        const st = try mesher.extractMesh(salloc, field);
        if (st.triangle_count < 200 or st.boundary_edges != 0 or st.surface_area <= 0.05) {
            return 0xDEAD0001;
        }
        acc = mix64(acc, st.mesh_hash);
        acc = mix64(acc, @as(u64, st.vertex_count));
        acc = mix64(acc, @as(u64, st.triangle_count));
        acc = mix64(acc, @as(u64, @as(u32, @bitCast(@as(i32, @intFromFloat(st.surface_area * 10000.0))))));
        acc = mix64(acc, @as(u64, @as(u32, @bitCast(@as(i32, @intFromFloat(st.signed_volume * 100000.0))))));
    }

    // Step 9..18: droplets merge and splash; extract watertight MC surface #2
    for (0..10) |_| {
        sys.step(0.012);
    }
    {
        var scratch_fba = std.heap.FixedBufferAllocator.init(try alloc.alloc(u8, 1536 * 1024));
        const salloc = scratch_fba.allocator();
        const field = try mesher.buildColorField(salloc, &sys);
        const st = try mesher.extractMesh(salloc, field);
        if (st.triangle_count < 200 or st.boundary_edges != 0 or st.signed_volume <= 0.005) {
            return 0xDEAD0002;
        }
        acc = mix64(acc, st.mesh_hash);
        acc = mix64(acc, @as(u64, st.vertex_count));
        acc = mix64(acc, @as(u64, st.triangle_count));
        acc = mix64(acc, @as(u64, @as(u32, @bitCast(@as(i32, @intFromFloat(st.surface_area * 10000.0))))));
        acc = mix64(acc, @as(u64, @as(u32, @bitCast(@as(i32, @intFromFloat(st.signed_volume * 100000.0))))));
    }

    return acc;
}

export fn benchmark() u64 {
    return runSimulation() catch 0xDEADFFFF;
}
