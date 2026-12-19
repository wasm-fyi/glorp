const std = @import("std");
const types = @import("types.zig");
const harmonics = @import("harmonics.zig");
const octree_mod = @import("octree.zig");

const Particle = types.Particle;
const Expansion = types.Expansion;
const Octree = octree_mod.Octree;

const Vec2d = @Vector(2, f64);

pub const SolverStats = struct {
    num_cells: u32,
    num_m2l: usize,
    num_p2p: usize,
    total_pot_energy: f64,
    total_kin_energy: f64,
    max_rel_pot_err: f64,
};

/// Direct near-field P2P interaction between target cell and source cell using SIMD128 f64x2.
fn evalP2P(particles: []Particle, t_start: u32, t_count: u32, s_start: u32, s_count: u32, eps2: f64) void {
    const t_end = t_start + t_count;
    const s_end = s_start + s_count;
    const eps2_v: Vec2d = @splat(eps2);
    const one_v: Vec2d = @splat(1.0);

    var i: u32 = t_start;
    while (i < t_end) : (i += 1) {
        const pi = &particles[i];
        const xi_v: Vec2d = @splat(pi.x);
        const yi_v: Vec2d = @splat(pi.y);
        const zi_v: Vec2d = @splat(pi.z);

        var pot_v: Vec2d = @splat(0.0);
        var ax_v: Vec2d = @splat(0.0);
        var ay_v: Vec2d = @splat(0.0);
        var az_v: Vec2d = @splat(0.0);

        var j: u32 = s_start;
        while (j + 2 <= s_end) : (j += 2) {
            const p0 = particles[j];
            const p1 = particles[j + 1];

            const dx = xi_v - Vec2d{ p0.x, p1.x };
            const dy = yi_v - Vec2d{ p0.y, p1.y };
            const dz = zi_v - Vec2d{ p0.z, p1.z };

            const m0: f64 = if (j == i) 0.0 else p0.mass;
            const m1: f64 = if (j + 1 == i) 0.0 else p1.mass;
            const mv = Vec2d{ m0, m1 };

            const r2 = dx * dx + dy * dy + dz * dz + eps2_v;
            const inv_r = one_v / @sqrt(r2);
            const inv_r3 = inv_r / r2;
            const m_inv_r3 = mv * inv_r3;

            pot_v += mv * inv_r;
            ax_v -= dx * m_inv_r3;
            ay_v -= dy * m_inv_r3;
            az_v -= dz * m_inv_r3;
        }

        var pot_sum = pot_v[0] + pot_v[1];
        var ax_sum = ax_v[0] + ax_v[1];
        var ay_sum = ay_v[0] + ay_v[1];
        var az_sum = az_v[0] + az_v[1];

        while (j < s_end) : (j += 1) {
            if (j == i) continue;
            const pj = particles[j];
            const dx = pi.x - pj.x;
            const dy = pi.y - pj.y;
            const dz = pi.z - pj.z;
            const r2 = dx * dx + dy * dy + dz * dz + eps2;
            const inv_r = 1.0 / @sqrt(r2);
            const m_inv_r3 = pj.mass * inv_r / r2;
            pot_sum += pj.mass * inv_r;
            ax_sum -= dx * m_inv_r3;
            ay_sum -= dy * m_inv_r3;
            az_sum -= dz * m_inv_r3;
        }

        pi.pot += pot_sum;
        pi.ax += ax_sum;
        pi.ay += ay_sum;
        pi.az += az_sum;
    }
}

/// Complete O(N) 3D Fast Multipole Method potential and acceleration pass.
pub fn evaluateFMM(
    particles: []Particle,
    tree: *Octree,
    multipoles: []Expansion,
    locals: []Expansion,
    theta: f64,
    eps2: f64,
) void {
    // Reset particle accumulators
    for (particles) |*p| {
        p.pot = 0.0;
        p.ax = 0.0;
        p.ay = 0.0;
        p.az = 0.0;
    }

    // 1. Build Morton-sorted adaptive octree
    tree.build(particles);
    const nc: usize = @intCast(tree.num_cells);

    for (0..nc) |ci| {
        multipoles[ci].zero();
        locals[ci].zero();
    }

    // 2. Upward Pass (bottom-up because BFS ordering guarantees parent < child)
    var idx_rev: usize = nc;
    while (idx_rev > 0) {
        idx_rev -= 1;
        const c = tree.cells[idx_rev];
        if (c.num_children == 0) {
            // Leaf: P2M
            const end = c.start + c.count;
            var pi: u32 = c.start;
            while (pi < end) : (pi += 1) {
                const p = particles[pi];
                harmonics.p2mAdd(&multipoles[idx_rev], p.x - c.cx, p.y - c.cy, p.z - c.cz, p.mass);
            }
        } else {
            // Internal: M2M from all children
            var k: u32 = 0;
            while (k < c.num_children) : (k += 1) {
                const cid = c.first_child + k;
                const ch = tree.cells[cid];
                harmonics.m2mAdd(&multipoles[idx_rev], &multipoles[cid], ch.cx - c.cx, ch.cy - c.cy, ch.cz - c.cz);
            }
        }
    }

    // 3. Dual-tree interaction lists
    tree.buildInteractionLists(theta);

    // 4. Far-field M2L translations
    for (tree.m2l_pairs[0..tree.num_m2l]) |pair| {
        const ct = tree.cells[pair.target];
        const cs = tree.cells[pair.source];
        harmonics.m2lAdd(
            &locals[pair.target],
            &multipoles[pair.source],
            ct.cx - cs.cx,
            ct.cy - cs.cy,
            ct.cz - cs.cz,
        );
    }

    // 5. Downward Pass (top-down because BFS ordering guarantees parent < child)
    for (0..nc) |ci| {
        const c = tree.cells[ci];
        if (c.num_children > 0) {
            var k: u32 = 0;
            while (k < c.num_children) : (k += 1) {
                const cid = c.first_child + k;
                const ch = tree.cells[cid];
                harmonics.l2lAdd(&locals[cid], &locals[ci], ch.cx - c.cx, ch.cy - c.cy, ch.cz - c.cz);
            }
        } else {
            // Leaf: L2P
            const end = c.start + c.count;
            var pi: u32 = c.start;
            while (pi < end) : (pi += 1) {
                const p = &particles[pi];
                const res = harmonics.l2pEval(&locals[ci], p.x - c.cx, p.y - c.cy, p.z - c.cz);
                p.pot += res.pot;
                p.ax += res.ax;
                p.ay += res.ay;
                p.az += res.az;
            }
        }
    }

    // 6. Near-field direct P2P evaluation
    for (tree.p2p_pairs[0..tree.num_p2p]) |pair| {
        const ct = tree.cells[pair.target];
        const cs = tree.cells[pair.source];
        evalP2P(particles, ct.start, ct.count, cs.start, cs.count, eps2);
    }
}

/// Direct O(N) spot check on a sample of particles to measure exact FMM potential accuracy.
pub fn measureMaxRelError(particles: []const Particle, eps2: f64, stride: usize) f64 {
    var max_rel: f64 = 0.0;
    var i: usize = 0;
    while (i < particles.len) : (i += stride) {
        const pi = particles[i];
        var exact_pot: f64 = 0.0;
        for (particles, 0..) |pj, j| {
            if (j == i) continue;
            const dx = pi.x - pj.x;
            const dy = pi.y - pj.y;
            const dz = pi.z - pj.z;
            exact_pot += pj.mass / @sqrt(dx * dx + dy * dy + dz * dz + eps2);
        }
        const denom = @max(@abs(exact_pot), 1e-12);
        const rel = @abs(pi.pot - exact_pot) / denom;
        if (rel > max_rel) max_rel = rel;
    }
    return max_rel;
}

/// Leapfrog Kick-Drift-Kick step over the particle system.
pub fn runSimulation(
    particles: []Particle,
    tree: *Octree,
    multipoles: []Expansion,
    locals: []Expansion,
    num_steps: usize,
    dt: f64,
    theta: f64,
    eps2: f64,
) SolverStats {
    evaluateFMM(particles, tree, multipoles, locals, theta, eps2);
    const max_rel_err = measureMaxRelError(particles, eps2, particles.len / 16);

    for (0..num_steps) |_| {
        // Half-kick + full drift
        const half_dt = 0.5 * dt;
        for (particles) |*p| {
            p.vx += half_dt * p.ax;
            p.vy += half_dt * p.ay;
            p.vz += half_dt * p.az;
            p.x += dt * p.vx;
            p.y += dt * p.vy;
            p.z += dt * p.vz;
        }

        // Recompute FMM gravitational field at new positions
        evaluateFMM(particles, tree, multipoles, locals, theta, eps2);

        // Second half-kick
        for (particles) |*p| {
            p.vx += half_dt * p.ax;
            p.vy += half_dt * p.ay;
            p.vz += half_dt * p.az;
        }
    }

    var pot_e: f64 = 0.0;
    var kin_e: f64 = 0.0;
    for (particles) |p| {
        pot_e += -0.5 * p.mass * p.pot;
        kin_e += 0.5 * p.mass * (p.vx * p.vx + p.vy * p.vy + p.vz * p.vz);
    }

    return .{
        .num_cells = tree.num_cells,
        .num_m2l = tree.num_m2l,
        .num_p2p = tree.num_p2p,
        .total_pot_energy = pot_e,
        .total_kin_energy = kin_e,
        .max_rel_pot_err = max_rel_err,
    };
}
