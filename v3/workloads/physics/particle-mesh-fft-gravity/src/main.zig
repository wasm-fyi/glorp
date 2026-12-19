const std = @import("std");
const particles_mod = @import("particles.zig");
const pm_mod = @import("pm_solver.zig");

const ParticleSystem = particles_mod.ParticleSystem;
const ParticleMeshSolver = pm_mod.ParticleMeshSolver;

const NX: usize = 64;
const NY: usize = 32;
const NZ: usize = 32;
const NUM_PARTICLES: usize = 16384;
const NUM_STEPS: usize = 10;
const BOX_SIZE: f64 = 32.0;
const GRAV_G: f64 = 1.0;
const SOFTENING: f64 = 0.65;
const DT: f64 = 0.032;

// Static memory64 arena (~8.5 MB), reset cleanly on every benchmark() call.
var arena_buf: [10 * 1024 * 1024]u8 align(32) = undefined;

inline fn hashF64(hasher: *std.hash.Wyhash, v: f64) void {
    // Normalize -0.0 to +0.0 for deterministic bit hashing
    const norm: f64 = if (v == 0.0) 0.0 else v;
    const bits: u64 = @bitCast(norm);
    hasher.update(std.mem.asBytes(&bits));
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    var ps = ParticleSystem.init(alloc, NUM_PARTICLES, BOX_SIZE) catch unreachable;
    ps.initAstrophysicalDisk(GRAV_G, 0x51a7_9c2d_4e8f_10b3);

    var solver = ParticleMeshSolver.init(alloc, NX, NY, NZ, BOX_SIZE, GRAV_G, SOFTENING) catch unreachable;

    // Initial force evaluation for KDK Leapfrog
    var max_rho = solver.depositCIC(&ps);
    solver.solvePoissonFFT();
    solver.computeGravitationalField();
    var u_pot = solver.interpolateForcesCIC(&ps);

    var hasher = std.hash.Wyhash.init(0x706d_6666_7433_6421);

    // Symplectic Kick-Drift-Kick (KDK) integration loop
    for (0..NUM_STEPS) |_| {
        ps.kick(0.5 * DT);
        ps.drift(DT);
        max_rho = solver.depositCIC(&ps);
        solver.solvePoissonFFT();
        solver.computeGravitationalField();
        u_pot = solver.interpolateForcesCIC(&ps);
        ps.kick(0.5 * DT);

        const diag = solver.computeDiagnostics(&ps, u_pot, max_rho);
        hashF64(&hasher, diag.kinetic_energy);
        hashF64(&hasher, diag.potential_energy);
        hashF64(&hasher, diag.virial_ratio);
        hashF64(&hasher, diag.ang_mom_z);
        hashF64(&hasher, diag.max_density);
        for (diag.power_spectrum) |pk| hashF64(&hasher, pk);
        for (diag.radial_profile) |rp| hashF64(&hasher, rp);
    }

    // Hash final potential field sample and particle phase-space coordinates
    var i: usize = 0;
    while (i < solver.re.len) : (i += 16) {
        hashF64(&hasher, solver.re[i]);
        hashF64(&hasher, solver.gx[i]);
    }
    var p: usize = 0;
    while (p < ps.count) : (p += 8) {
        hashF64(&hasher, ps.x[p]);
        hashF64(&hasher, ps.y[p]);
        hashF64(&hasher, ps.z[p]);
        hashF64(&hasher, ps.vx[p]);
        hashF64(&hasher, ps.vy[p]);
        hashF64(&hasher, ps.vz[p]);
    }

    return hasher.final();
}
