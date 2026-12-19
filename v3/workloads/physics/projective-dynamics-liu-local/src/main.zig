const std = @import("std");
const mesh_mod = @import("mesh.zig");
const solver_mod = @import("solver.zig");

const TetMesh = mesh_mod.TetMesh;
const ProjectiveDynamicsSolver = solver_mod.ProjectiveDynamicsSolver;

// 16 x 5 x 5 = 400 vertices (1200 DOFs), 15 * 4 * 4 * 5 = 1200 Kuhn tetrahedra
const NX: usize = 16;
const NY: usize = 5;
const NZ: usize = 5;
const NUM_STEPS: usize = 18;
const LOCAL_GLOBAL_ITERS: usize = 14;
const HUGE_DT: f64 = 1.0 / 24.0; // 41.7 ms huge implicit timestep

// Static memory64 arena (~4 MB), cleanly reset every benchmark() invocation.
var arena_buf: [4 * 1024 * 1024]u8 align(32) = undefined;

inline fn hashF64(hasher: *std.hash.Wyhash, v: f64) void {
    const norm: f64 = if (v == 0.0) 0.0 else v;
    const bits: u64 = @bitCast(norm);
    hasher.update(std.mem.asBytes(&bits));
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    var mesh = TetMesh.createCantileverBeam(
        alloc,
        NX,
        NY,
        NZ,
        3.2, // 3.2 m beam length
        0.72, // 0.72 m height
        0.72, // 0.72 m depth
        45.0, // density kg/m^3
        6500.0, // shear stiffness mu (Pa)
    ) catch unreachable;

    var pd = ProjectiveDynamicsSolver.init(alloc, &mesh, HUGE_DT) catch unreachable;

    var hasher = std.hash.Wyhash.init(0x7064_6c69_7532_3037);
    const nnz_u64: u64 = @intCast(pd.cholesky.nnz_l);
    hasher.update(std.mem.asBytes(&nnz_u64));

    for (0..NUM_STEPS) |step_idx| {
        const diag = pd.step(&mesh, step_idx, LOCAL_GLOBAL_ITERS);
        hashF64(&hasher, diag.elastic_energy);
        hashF64(&hasher, diag.kinetic_energy);
        hashF64(&hasher, diag.min_det_f);
        hashF64(&hasher, diag.max_det_f);
        hashF64(&hasher, diag.tip_deflection_y);
        hashF64(&hasher, diag.tip_twist_z);
    }

    // Hash final deformed vertex coordinates and velocities
    for (0..mesh.num_verts) |i| {
        const p = mesh.pos[i];
        const v = mesh.vel[i];
        hashF64(&hasher, p[0]);
        hashF64(&hasher, p[1]);
        hashF64(&hasher, p[2]);
        hashF64(&hasher, v[0]);
        hashF64(&hasher, v[1]);
        hashF64(&hasher, v[2]);
    }

    return hasher.final();
}
