const std = @import("std");

pub const MAX_DIM: usize = 16;

pub const EvalFn = *const fn (x: []const f64) f64;

/// SIMD ray evaluation: dst = x + alpha * d (dim padded to multiple of 4).
pub inline fn simdAddScaled(dst: *[MAX_DIM]f64, x: *const [MAX_DIM]f64, d: *const [MAX_DIM]f64, alpha: f64) void {
    const va: @Vector(4, f64) = @splat(alpha);
    comptime var i: usize = 0;
    inline while (i < MAX_DIM) : (i += 4) {
        const vx: @Vector(4, f64) = x[i..][0..4].*;
        const vd: @Vector(4, f64) = d[i..][0..4].*;
        dst[i..][0..4].* = vx + va * vd;
    }
}

pub inline fn simdNormSq(v: *const [MAX_DIM]f64, dim: usize) f64 {
    var acc: @Vector(4, f64) = @splat(0.0);
    var i: usize = 0;
    while (i + 4 <= dim) : (i += 4) {
        const vv: @Vector(4, f64) = v[i..][0..4].*;
        acc += vv * vv;
    }
    var s = @reduce(.Add, acc);
    while (i < dim) : (i += 1) {
        s += v[i] * v[i];
    }
    return s;
}

const LineState = struct {
    dim: usize,
    x: *const [MAX_DIM]f64,
    d: *const [MAX_DIM]f64,
    f: EvalFn,
    trial: [MAX_DIM]f64 = @splat(0.0),
    evals: u32 = 0,

    fn evalAt(self: *LineState, alpha: f64) f64 {
        simdAddScaled(&self.trial, self.x, self.d, alpha);
        self.evals += 1;
        return self.f(self.trial[0..self.dim]);
    }
};

const Bracket = struct {
    ax: f64,
    bx: f64,
    cx: f64,
    fa: f64,
    fb: f64,
    fc: f64,
};

fn bracketMinimum(ls: *LineState, f0: f64) Bracket {
    const gold: f64 = 1.6180339887498949;
    const glimit: f64 = 100.0;
    const tiny: f64 = 1e-20;

    var ax: f64 = 0.0;
    var bx: f64 = 0.2;
    var fa: f64 = f0;
    var fb: f64 = ls.evalAt(bx);

    if (fb > fa) {
        // Flip search direction along ray
        const tmp_x = ax;
        ax = bx;
        bx = tmp_x;
        const tmp_f = fa;
        fa = fb;
        fb = tmp_f;
    }

    var cx: f64 = bx + gold * (bx - ax);
    var fc: f64 = ls.evalAt(cx);

    var steps: usize = 0;
    while (fb > fc and steps < 40) : (steps += 1) {
        const r = (bx - ax) * (fb - fc);
        const q = (bx - cx) * (fb - fa);
        var denom = q - r;
        if (@abs(denom) < tiny) denom = if (denom >= 0.0) tiny else -tiny;
        var u = bx - ((bx - cx) * q - (bx - ax) * r) / (2.0 * denom);
        const ulim = bx + glimit * (cx - bx);
        var fu: f64 = undefined;

        if ((bx - u) * (u - cx) > 0.0) {
            fu = ls.evalAt(u);
            if (fu < fc) {
                ax = bx;
                bx = u;
                fa = fb;
                fb = fu;
                break;
            } else if (fu > fb) {
                cx = u;
                fc = fu;
                break;
            }
            u = cx + gold * (cx - bx);
            fu = ls.evalAt(u);
        } else if ((cx - u) * (u - ulim) > 0.0) {
            fu = ls.evalAt(u);
            if (fu < fc) {
                bx = cx;
                cx = u;
                u = cx + gold * (cx - bx);
                fb = fc;
                fc = fu;
                fu = ls.evalAt(u);
            }
        } else if ((u - ulim) * (ulim - cx) >= 0.0) {
            u = ulim;
            fu = ls.evalAt(u);
        } else {
            u = cx + gold * (cx - bx);
            fu = ls.evalAt(u);
        }

        ax = bx;
        bx = cx;
        cx = u;
        fa = fb;
        fb = fc;
        fc = fu;
    }

    return .{ .ax = ax, .bx = bx, .cx = cx, .fa = fa, .fb = fb, .fc = fc };
}

pub const LineResult = struct {
    alpha: f64,
    f_min: f64,
    evals: u32,
};

/// Brent 1D parabolic + golden-section line minimizer along ray x + alpha * d.
pub fn brentLineMinimize(
    dim: usize,
    x: *const [MAX_DIM]f64,
    d: *const [MAX_DIM]f64,
    f0: f64,
    f: EvalFn,
    tol: f64,
) LineResult {
    var ls = LineState{ .dim = dim, .x = x, .d = d, .f = f };
    const br = bracketMinimum(&ls, f0);

    const cgold: f64 = 0.3819660112501051;
    const zeps: f64 = 1e-12;

    var a = @min(br.ax, br.cx);
    var b = @max(br.ax, br.cx);
    var x_min = br.bx;
    var w = br.bx;
    var v = br.bx;
    var fx = br.fb;
    var fw = br.fb;
    var fv = br.fb;

    var e: f64 = 0.0;
    var d_step: f64 = 0.0;

    for (0..64) |_| {
        const xm = 0.5 * (a + b);
        const tol1 = tol * @abs(x_min) + zeps;
        const tol2 = 2.0 * tol1;
        if (@abs(x_min - xm) <= tol2 - 0.5 * (b - a)) break;

        var use_golden = true;
        if (@abs(e) > tol1) {
            const r = (x_min - w) * (fx - fv);
            var q = (x_min - v) * (fx - fw);
            var p = (x_min - v) * q - (x_min - w) * r;
            q = 2.0 * (q - r);
            if (q > 0.0) p = -p;
            q = @abs(q);
            const etemp = e;
            e = d_step;
            if (@abs(p) < @abs(0.5 * q * etemp) and p > q * (a - x_min) and p < q * (b - x_min)) {
                d_step = p / q;
                const u_cand = x_min + d_step;
                if (u_cand - a < tol2 or b - u_cand < tol2) {
                    d_step = if (xm - x_min >= 0.0) tol1 else -tol1;
                }
                use_golden = false;
            }
        }
        if (use_golden) {
            e = if (x_min >= xm) (a - x_min) else (b - x_min);
            d_step = cgold * e;
        }

        const u = if (@abs(d_step) >= tol1)
            (x_min + d_step)
        else
            (x_min + (if (d_step >= 0.0) tol1 else -tol1));
        const fu = ls.evalAt(u);

        if (fu <= fx) {
            if (u >= x_min) a = x_min else b = x_min;
            v = w;
            w = x_min;
            x_min = u;
            fv = fw;
            fw = fx;
            fx = fu;
        } else {
            if (u < x_min) a = u else b = u;
            if (fu <= fw or w == x_min) {
                v = w;
                w = u;
                fv = fw;
                fw = fu;
            } else if (fu <= fv or v == x_min or v == w) {
                v = u;
                fv = fu;
            }
        }
    }

    return .{ .alpha = x_min, .f_min = fx, .evals = ls.evals };
}
