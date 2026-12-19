const std = @import("std");
const mesh_mod = @import("mesh.zig");
const nh = @import("neohookean.zig");

const TetMesh = mesh_mod.TetMesh;
const ElementHessian = nh.ElementHessian;

const Vec2d = @Vector(2, f64);

pub const Workspace = struct {
    x_tilde: []f64,
    x_trial: []f64,
    grad: []f64,
    f_int: []f64,
    dx: []f64,
    r: []f64,
    z: []f64,
    p: []f64,
    ap: []f64,
    diag: []f64,
    inv_diag: []f64,
    contact_k: []f64,
    hessians: []ElementHessian,

    pub fn init(alloc: std.mem.Allocator, num_dofs: usize, num_tets: usize) !Workspace {
        return .{
            .x_tilde = try alloc.alloc(f64, num_dofs),
            .x_trial = try alloc.alloc(f64, num_dofs),
            .grad = try alloc.alloc(f64, num_dofs),
            .f_int = try alloc.alloc(f64, num_dofs),
            .dx = try alloc.alloc(f64, num_dofs),
            .r = try alloc.alloc(f64, num_dofs),
            .z = try alloc.alloc(f64, num_dofs),
            .p = try alloc.alloc(f64, num_dofs),
            .ap = try alloc.alloc(f64, num_dofs),
            .diag = try alloc.alloc(f64, num_dofs),
            .inv_diag = try alloc.alloc(f64, num_dofs),
            .contact_k = try alloc.alloc(f64, num_dofs),
            .hessians = try alloc.alloc(ElementHessian, num_tets),
        };
    }
};

pub const StepDiagnostics = struct {
    total_cg_iters: u32,
    line_search_steps: u32,
    elastic_energy: f64,
    min_j: f64,
    max_j: f64,
    inverted_count: u32,
};

fn dotSimd(a: []const f64, b: []const f64) f64 {
    var acc0: Vec2d = @splat(0.0);
    var acc1: Vec2d = @splat(0.0);
    var i: usize = 0;
    while (i + 4 <= a.len) : (i += 4) {
        const va0 = Vec2d{ a[i], a[i + 1] };
        const vb0 = Vec2d{ b[i], b[i + 1] };
        const va1 = Vec2d{ a[i + 2], a[i + 3] };
        const vb1 = Vec2d{ b[i + 2], b[i + 3] };
        acc0 += va0 * vb0;
        acc1 += va1 * vb1;
    }
    const acc = acc0 + acc1;
    var sum = acc[0] + acc[1];
    while (i < a.len) : (i += 1) {
        sum += a[i] * b[i];
    }
    return sum;
}

fn axpySimd(y: []f64, alpha: f64, x: []const f64) void {
    const va: Vec2d = @splat(alpha);
    var i: usize = 0;
    while (i + 2 <= y.len) : (i += 2) {
        const vy = Vec2d{ y[i], y[i + 1] };
        const vx = Vec2d{ x[i], x[i + 1] };
        const res = vy + va * vx;
        y[i] = res[0];
        y[i + 1] = res[1];
    }
    while (i < y.len) : (i += 1) {
        y[i] += alpha * x[i];
    }
}

fn zeroPinned(m: *const TetMesh, v: []f64) void {
    for (0..m.num_nodes) |nid| {
        if (m.pinned[nid] != 0) {
            const b = nid * 3;
            v[b + 0] = 0.0;
            v[b + 1] = 0.0;
            v[b + 2] = 0.0;
        }
    }
}

/// Incremental potential E(x) = 0.5*(x - x_tilde)^T M (x - x_tilde) + h^2*(Psi(x) + E_contact(x))
fn evalIncrementalPotential(
    m: *const TetMesh,
    x: []const f64,
    x_tilde: []const f64,
    h2: f64,
    floor_y: f64,
    contact_k: f64,
) f64 {
    var inertial: f64 = 0.0;
    for (0..m.num_dofs) |i| {
        const d = x[i] - x_tilde[i];
        inertial += 0.5 * m.mass[i] * d * d;
    }

    var contact_e: f64 = 0.0;
    for (0..m.num_nodes) |nid| {
        if (m.pinned[nid] != 0) continue;
        const y = x[nid * 3 + 1];
        if (y < floor_y) {
            const pen = floor_y - y;
            contact_e += 0.5 * contact_k * pen * pen;
        }
    }

    const stats = nh.evaluateMesh(m, x, null, null);
    return inertial + h2 * (stats.elastic_energy + contact_e);
}

/// Implicit Backward Euler step via Projected Newton-Raphson + Jacobi-PCG + Armijo Line Search.
pub fn stepNewtonCG(
    m: *TetMesh,
    ws: *Workspace,
    dt: f64,
    damping: f64,
    floor_y: f64,
    contact_stiff: f64,
    newton_iters: usize,
    max_cg_iters: u32,
) StepDiagnostics {
    const nd = m.num_dofs;
    const h2 = dt * dt;

    // Predictive inertial target x_tilde = x_n + dt * damp * v_n + dt^2 * g
    for (0..m.num_nodes) |nid| {
        const b = nid * 3;
        if (m.pinned[nid] != 0) {
            ws.x_tilde[b + 0] = m.x[b + 0];
            ws.x_tilde[b + 1] = m.x[b + 1];
            ws.x_tilde[b + 2] = m.x[b + 2];
        } else {
            ws.x_tilde[b + 0] = m.x[b + 0] + dt * damping * m.v[b + 0];
            ws.x_tilde[b + 1] = m.x[b + 1] + dt * damping * m.v[b + 1] + h2 * (-9.81);
            ws.x_tilde[b + 2] = m.x[b + 2] + dt * damping * m.v[b + 2];
        }
    }

    // Save x_n in x_trial temporarily? No, keep x_n in a small velocity update after Newton!
    // We store current iterate in m.x and compute v_next = (x_new - x_old) / dt using x_prev.
    var diag_out = StepDiagnostics{
        .total_cg_iters = 0,
        .line_search_steps = 0,
        .elastic_energy = 0.0,
        .min_j = 1.0,
        .max_j = 1.0,
        .inverted_count = 0,
    };

    // Remember x_old via x_tilde? Better: compute v_next = damping*v_n + (x_new - x_tilde)/dt + dt*g
    // Wait: x_tilde = x_n + dt*damping*v_n + h2*g => x_new - x_n = (x_new - x_tilde) + dt*damping*v_n + h2*g!
    // Exact without extra buffer!

    for (0..newton_iters) |_| {
        const e_stats = nh.evaluateMesh(m, m.x, ws.f_int, ws.hessians);
        diag_out.elastic_energy = e_stats.elastic_energy;
        diag_out.min_j = e_stats.min_j;
        diag_out.max_j = e_stats.max_j;
        diag_out.inverted_count = e_stats.inverted_count;

        @memset(ws.contact_k, 0.0);

        // Assemble gradient g = M*(x - x_tilde) - h^2*(f_int + f_contact)
        var current_e: f64 = h2 * e_stats.elastic_energy;
        for (0..m.num_nodes) |nid| {
            const b = nid * 3;
            inline for (0..3) |d| {
                const diff = m.x[b + d] - ws.x_tilde[b + d];
                current_e += 0.5 * m.mass[b + d] * diff * diff;
                ws.grad[b + d] = m.mass[b + d] * diff - h2 * ws.f_int[b + d];
            }
            if (m.pinned[nid] == 0) {
                const y = m.x[b + 1];
                if (y < floor_y) {
                    const pen = floor_y - y;
                    current_e += h2 * 0.5 * contact_stiff * pen * pen;
                    ws.grad[b + 1] -= h2 * contact_stiff * pen;
                    ws.contact_k[b + 1] = h2 * contact_stiff;
                }
            }
        }
        zeroPinned(m, ws.grad);

        const grad_norm2 = dotSimd(ws.grad, ws.grad);
        if (grad_norm2 < 1e-16) break;

        // Jacobi diagonal preconditioner for A = M + contact_k + h^2 * H^+(x)
        for (0..nd) |i| {
            ws.diag[i] = m.mass[i] + ws.contact_k[i];
        }
        nh.assembleHessianDiag(m, ws.hessians, h2, ws.diag);
        for (0..m.num_nodes) |nid| {
            const b = nid * 3;
            const free = m.pinned[nid] == 0;
            inline for (0..3) |d| {
                const val = ws.diag[b + d];
                ws.inv_diag[b + d] = if (free and val > 1e-18) 1.0 / val else 0.0;
            }
        }

        // Solve A * dx = -grad via Jacobi-PCG
        @memset(ws.dx, 0.0);
        for (0..nd) |i| {
            ws.r[i] = -ws.grad[i];
            ws.z[i] = ws.inv_diag[i] * ws.r[i];
            ws.p[i] = ws.z[i];
        }

        var rz_old = dotSimd(ws.r, ws.z);
        const tol2 = 1e-10 * grad_norm2 + 1e-22;

        var cg_it: u32 = 0;
        if (rz_old > 1e-30) {
            while (cg_it < max_cg_iters) {
                cg_it += 1;
                for (0..nd) |i| {
                    ws.ap[i] = (m.mass[i] + ws.contact_k[i]) * ws.p[i];
                }
                nh.addHessianMatVec(m, ws.hessians, ws.p, h2, ws.ap);
                zeroPinned(m, ws.ap);

                const p_ap = dotSimd(ws.p, ws.ap);
                if (p_ap <= 1e-30) break;

                const alpha = rz_old / p_ap;
                axpySimd(ws.dx, alpha, ws.p);
                axpySimd(ws.r, -alpha, ws.ap);

                const r_norm2 = dotSimd(ws.r, ws.r);
                if (r_norm2 <= tol2) break;

                var rz_new: f64 = 0.0;
                for (0..nd) |i| {
                    ws.z[i] = ws.inv_diag[i] * ws.r[i];
                    rz_new += ws.r[i] * ws.z[i];
                }
                const beta = rz_new / rz_old;
                for (0..nd) |i| {
                    ws.p[i] = ws.z[i] + beta * ws.p[i];
                }
                rz_old = rz_new;
            }
        }
        diag_out.total_cg_iters += cg_it;

        // Armijo backtracking line search guaranteeing strict energy descent
        const slope = dotSimd(ws.grad, ws.dx);
        if (slope >= 0.0) break;

        var step_alpha: f64 = 1.0;
        var accepted = false;
        for (0..8) |_| {
            diag_out.line_search_steps += 1;
            for (0..nd) |i| {
                ws.x_trial[i] = m.x[i] + step_alpha * ws.dx[i];
            }
            const trial_e = evalIncrementalPotential(m, ws.x_trial, ws.x_tilde, h2, floor_y, contact_stiff);
            if (trial_e <= current_e + 1e-4 * step_alpha * slope) {
                @memcpy(m.x, ws.x_trial);
                accepted = true;
                break;
            }
            step_alpha *= 0.5;
        }
        if (!accepted) break;
    }

    // Finalize velocity v_{n+1} = (x_{n+1} - x_n) / dt
    const inv_dt = 1.0 / dt;
    for (0..m.num_nodes) |nid| {
        const b = nid * 3;
        if (m.pinned[nid] != 0) {
            m.v[b + 0] = 0.0;
            m.v[b + 1] = 0.0;
            m.v[b + 2] = 0.0;
        } else {
            m.v[b + 0] = damping * m.v[b + 0] + (m.x[b + 0] - ws.x_tilde[b + 0]) * inv_dt;
            m.v[b + 1] = damping * m.v[b + 1] + (m.x[b + 1] - ws.x_tilde[b + 1]) * inv_dt + dt * (-9.81);
            m.v[b + 2] = damping * m.v[b + 2] + (m.x[b + 2] - ws.x_tilde[b + 2]) * inv_dt;
        }
    }

    // Refresh final step metrics
    const final_stats = nh.evaluateMesh(m, m.x, null, null);
    diag_out.elastic_energy = final_stats.elastic_energy;
    diag_out.min_j = final_stats.min_j;
    diag_out.max_j = final_stats.max_j;
    diag_out.inverted_count = final_stats.inverted_count;

    return diag_out;
}
