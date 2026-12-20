const std = @import("std");
const stencil = @import("stencil.zig");

pub const CgStats = struct {
    iters: usize,
    rel_res: f64,
};

fn dot(a: []const f64, b: []const f64) f64 {
    var acc: f64 = 0.0;
    for (a, b) |x, y| {
        acc += x * y;
    }
    return acc;
}

/// Matrix-free SSOR-Preconditioned Conjugate Gradient solver for A w = q.
pub fn solveBiharmonicPcg(
    alloc: std.mem.Allocator,
    spec: stencil.GridSpec,
    q: []const f64,
    w: []f64,
    tol: f64,
    max_iters: usize,
) !CgStats {
    const n = spec.totalNodes();
    const r = try alloc.alloc(f64, n);
    defer alloc.free(r);
    const z = try alloc.alloc(f64, n);
    defer alloc.free(z);
    const p = try alloc.alloc(f64, n);
    defer alloc.free(p);
    const ap = try alloc.alloc(f64, n);
    defer alloc.free(ap);

    @memset(w, 0.0);
    @memcpy(r, q);

    const b_norm = @sqrt(dot(q, q));
    if (b_norm == 0.0) {
        return CgStats{ .iters = 0, .rel_res = 0.0 };
    }

    // Double-sweep SSOR preconditioner (omega = 1.25)
    stencil.applySsorPrecond(spec, r, z, 1.25);
    @memcpy(p, z);
    var rz_old = dot(r, z);

    var iters: usize = 0;
    var rel_res: f64 = 1.0;

    while (iters < max_iters) {
        stencil.applyBiharmonic(spec, p, ap);
        const pap = dot(p, ap);
        if (pap <= 0.0) break;

        const alpha = rz_old / pap;
        for (0..n) |i| {
            w[i] += alpha * p[i];
            r[i] -= alpha * ap[i];
        }

        iters += 1;
        rel_res = @sqrt(dot(r, r)) / b_norm;
        if (rel_res <= tol) break;

        stencil.applySsorPrecond(spec, r, z, 1.25);
        const rz_new = dot(r, z);
        const beta = rz_new / rz_old;
        for (0..n) |i| {
            p[i] = z[i] + beta * p[i];
        }
        rz_old = rz_new;
    }

    return CgStats{ .iters = iters, .rel_res = rel_res };
}
