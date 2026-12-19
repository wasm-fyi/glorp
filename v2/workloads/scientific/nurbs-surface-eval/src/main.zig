const std = @import("std");
const nurbs = @import("nurbs.zig");
const surfaces = @import("surfaces.zig");

var g_arena_buf: [256 * 1024]u8 = undefined;

inline fn fnvMix(h: u64, v: u64) u64 {
    var x = h ^ v;
    x *%= 1099511628211;
    return x;
}

inline fn quantizeF64(val: f64, scale: f64) u64 {
    const scaled = val * scale;
    const clamped = std.math.clamp(scaled, -9.0e15, 9.0e15);
    const rounded: i64 = @intFromFloat(@round(clamped));
    return @bitCast(rounded);
}

const GridStats = struct {
    area: f64,
    total_abs_k: f64,
    total_k_signed: f64,
    mean_h_sq: f64,
    digest: u64,
};

fn evaluateGrid(surf: *const nurbs.NurbsSurface, nu_samples: usize, nv_samples: usize, seed: u64) GridStats {
    const u_min = surf.uMin();
    const u_max = surf.uMax();
    const v_min = surf.vMin();
    const v_max = surf.vMax();

    const du = (u_max - u_min) / @as(f64, @floatFromInt(nu_samples));
    const dv = (v_max - v_min) / @as(f64, @floatFromInt(nv_samples));

    var area: f64 = 0.0;
    var total_abs_k: f64 = 0.0;
    var total_k_signed: f64 = 0.0;
    var mean_h_sq: f64 = 0.0;
    var h = seed;

    for (0..nu_samples) |iu| {
        // Midpoint quadrature avoids pole degeneracies on closed sphere/torus seams
        const u = u_min + (@as(f64, @floatFromInt(iu)) + 0.5) * du;
        for (0..nv_samples) |iv| {
            const v = v_min + (@as(f64, @floatFromInt(iv)) + 0.5) * dv;
            const res = nurbs.evalSurface(surf, u, v);
            const dA = res.area_elem * du * dv;

            area += dA;
            total_abs_k += @abs(res.gaussian_k) * dA;
            total_k_signed += res.gaussian_k * dA;
            mean_h_sq += res.mean_h * res.mean_h * dA;

            if (((iu + iv) & 3) == 0) {
                h = fnvMix(h, quantizeF64(res.pos[0], 1e6));
                h = fnvMix(h, quantizeF64(res.pos[1], 1e6));
                h = fnvMix(h, quantizeF64(res.pos[2], 1e6));
                h = fnvMix(h, quantizeF64(res.normal[0], 1e6));
                h = fnvMix(h, quantizeF64(res.gaussian_k, 1e5));
                h = fnvMix(h, quantizeF64(res.mean_h, 1e5));
            }
        }
    }

    return .{
        .area = area,
        .total_abs_k = total_abs_k,
        .total_k_signed = total_k_signed,
        .mean_h_sq = mean_h_sq,
        .digest = h,
    };
}

fn verifyAnalyticGeometry(sphere: *const nurbs.NurbsSurface, torus: *const nurbs.NurbsSurface) bool {
    const r_sph: f64 = 2.5;
    const expected_k = 1.0 / (r_sph * r_sph);
    const expected_h_sq = expected_k;

    // Sample interior points on the NURBS sphere and verify constant Gaussian curvature K = 1/R^2
    const u_pts = [_]f64{ 0.08, 0.21, 0.43, 0.67, 0.89 };
    const v_pts = [_]f64{ 0.20, 0.35, 0.50, 0.65, 0.80 };
    for (u_pts) |u| {
        for (v_pts) |v| {
            const s = nurbs.evalSurface(sphere, u, v);
            const r2 = s.pos[0] * s.pos[0] + s.pos[1] * s.pos[1] + s.pos[2] * s.pos[2];
            if (@abs(r2 - r_sph * r_sph) > 1e-10) return false;
            if (@abs(s.gaussian_k - expected_k) > 1e-8) return false;
            if (@abs(s.mean_h * s.mean_h - expected_h_sq) > 1e-8) return false;
        }
    }

    // Verify torus point lies at minor radius r=1.0 around major circle R=3.0
    const big_r: f64 = 3.0;
    const small_r: f64 = 1.0;
    for (u_pts) |u| {
        for (v_pts) |v| {
            const t = nurbs.evalSurface(torus, u, v);
            const rho = @sqrt(t.pos[0] * t.pos[0] + t.pos[1] * t.pos[1]);
            const dist2 = (rho - big_r) * (rho - big_r) + t.pos[2] * t.pos[2];
            if (@abs(dist2 - small_r * small_r) > 1e-10) return false;
        }
    }
    return true;
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();

    const sphere = surfaces.buildSphere(alloc, 2.5) catch return 0xDEAD0001;
    const torus = surfaces.buildTorus(alloc, 3.0, 1.0) catch return 0xDEAD0002;
    const blade = surfaces.buildTurbineBlade(alloc) catch return 0xDEAD0003;
    const saddle = surfaces.buildFreeformSaddle(alloc) catch return 0xDEAD0004;

    if (!verifyAnalyticGeometry(&sphere, &torus)) {
        return 0xDEAD0005;
    }

    const s1 = evaluateGrid(&sphere, 56, 40, 14695981039346656037);
    const s2 = evaluateGrid(&torus, 64, 48, s1.digest);
    const s3 = evaluateGrid(&blade, 64, 48, s2.digest);
    const s4 = evaluateGrid(&saddle, 64, 64, s3.digest);

    // Gauss-Bonnet invariant checks:
    // Sphere integral K dA == 4 * pi (~12.56637)
    if (@abs(s1.total_k_signed - 4.0 * std.math.pi) > 0.05) return 0xDEAD0006;
    // Closed Torus Euler characteristic == 0 => integral K dA == 0
    if (@abs(s2.total_k_signed) > 0.05) return 0xDEAD0007;

    var h = s4.digest;
    h = fnvMix(h, quantizeF64(s1.area + s2.area + s3.area + s4.area, 1e5));
    h = fnvMix(h, quantizeF64(s1.total_abs_k + s2.total_abs_k + s3.total_abs_k + s4.total_abs_k, 1e5));
    h = fnvMix(h, quantizeF64(s1.mean_h_sq + s2.mean_h_sq + s3.mean_h_sq + s4.mean_h_sq, 1e4));
    return h;
}
