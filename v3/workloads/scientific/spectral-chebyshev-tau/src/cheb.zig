const std = @import("std");

const Vec2 = @Vector(2, f64);

pub const ChebyshevSpace = struct {
    n: usize, // degree N (M = N + 1 modes)
    m: usize,
    d1: []f64, // (m x m)
    d2: []f64, // (m x m)
    d4: []f64, // (m x m)
    cos_nodes: []f64, // M Gauss-Lobatto nodes x_j = cos(pi * j / N)

    pub fn init(alloc: std.mem.Allocator, n: usize) !ChebyshevSpace {
        const m = n + 1;
        const d1 = try alloc.alloc(f64, m * m);
        const d2 = try alloc.alloc(f64, m * m);
        const d4 = try alloc.alloc(f64, m * m);
        const cos_nodes = try alloc.alloc(f64, m);

        @memset(d1, 0.0);
        @memset(d2, 0.0);
        @memset(d4, 0.0);

        // Build exact Chebyshev modal differentiation matrix D1:
        // (T_p)' = 2 * p * sum_{q < p, p-q odd} (1 / c_q) * T_q, where c_0 = 2, c_q = 1
        for (1..m) |p| {
            var q: usize = if ((p & 1) == 1) 0 else 1;
            while (q < p) : (q += 2) {
                const cq: f64 = if (q == 0) 2.0 else 1.0;
                d1[q * m + p] = (2.0 * @as(f64, @floatFromInt(p))) / cq;
            }
        }

        matMul(m, d1, d1, d2);
        matMul(m, d2, d2, d4);

        const nf: f64 = @floatFromInt(n);
        for (0..m) |j| {
            const jf: f64 = @floatFromInt(j);
            cos_nodes[j] = @cos(std.math.pi * jf / nf);
        }

        return .{
            .n = n,
            .m = m,
            .d1 = d1,
            .d2 = d2,
            .d4 = d4,
            .cos_nodes = cos_nodes,
        };
    }

    pub fn evalAtNodes(self: *const ChebyshevSpace, coeffs: []const f64, vals: []f64) void {
        const m = self.m;
        for (0..m) |j| {
            const x = self.cos_nodes[j];
            // Clenshaw recurrence
            var b1: f64 = 0.0;
            var b2: f64 = 0.0;
            var k: usize = m;
            while (k > 1) {
                k -= 1;
                const b0 = 2.0 * x * b1 - b2 + coeffs[k];
                b2 = b1;
                b1 = b0;
            }
            vals[j] = x * b1 - b2 + coeffs[0];
        }
    }

    pub fn projectToModes(self: *const ChebyshevSpace, vals: []const f64, coeffs: []f64) void {
        // DCT-I modal transform on Gauss-Lobatto nodes
        const m = self.m;
        const n = self.n;
        const nf: f64 = @floatFromInt(n);
        for (0..m) |k| {
            const ck: f64 = if (k == 0 or k == n) 2.0 else 1.0;
            const kf: f64 = @floatFromInt(k);
            var sum: f64 = 0.0;
            for (0..m) |j| {
                const cj: f64 = if (j == 0 or j == n) 2.0 else 1.0;
                const jf: f64 = @floatFromInt(j);
                sum += (vals[j] / cj) * @cos(std.math.pi * kf * jf / nf);
            }
            coeffs[k] = (2.0 / (ck * nf)) * sum;
        }
    }

    pub fn buildProductMatrix(self: *const ChebyshevSpace, a: []const f64, out_mat: []f64) void {
        // Modal multiplication matrix M_a such that (M_a * b)_k = (a * b)_k
        // Using T_i * T_j = 0.5 * (T_{i+j} + T_{|i-j|})
        const m = self.m;
        @memset(out_mat, 0.0);
        for (0..m) |i| {
            const ai = 0.5 * a[i];
            if (ai == 0.0) continue;
            for (0..m) |j| {
                const kp = i + j;
                if (kp < m) {
                    out_mat[kp * m + j] += ai;
                }
                const km = if (i >= j) i - j else j - i;
                if (km < m) {
                    out_mat[km * m + j] += ai;
                }
            }
        }
    }
};

pub fn matMul(m: usize, a: []const f64, b: []const f64, c: []f64) void {
    for (0..m) |i| {
        for (0..m) |j| {
            var acc = Vec2{ 0.0, 0.0 };
            var k: usize = 0;
            while (k + 1 < m) : (k += 2) {
                const va = Vec2{ a[i * m + k], a[i * m + k + 1] };
                const vb = Vec2{ b[k * m + j], b[(k + 1) * m + j] };
                acc += va * vb;
            }
            var sum = acc[0] + acc[1];
            if (k < m) {
                sum += a[i * m + k] * b[k * m + j];
            }
            c[i * m + j] = sum;
        }
    }
}

pub fn matVec(m: usize, a: []const f64, x: []const f64, y: []f64) void {
    for (0..m) |i| {
        const row = a[i * m .. i * m + m];
        var acc = Vec2{ 0.0, 0.0 };
        var k: usize = 0;
        while (k + 1 < m) : (k += 2) {
            const vr = Vec2{ row[k], row[k + 1] };
            const vx = Vec2{ x[k], x[k + 1] };
            acc += vr * vx;
        }
        var sum = acc[0] + acc[1];
        if (k < m) {
            sum += row[k] * x[k];
        }
        y[i] = sum;
    }
}

pub fn solveLinearSystem(n: usize, a: []f64, b: []f64) bool {
    // Gaussian elimination with partial pivoting (in-place on a and b)
    for (0..n) |col| {
        var piv = col;
        var best = @abs(a[col * n + col]);
        for ((col + 1)..n) |r| {
            const v = @abs(a[r * n + col]);
            if (v > best) {
                best = v;
                piv = r;
            }
        }
        if (best < 1e-15) return false;

        if (piv != col) {
            for (col..n) |c| {
                const tmp = a[col * n + c];
                a[col * n + c] = a[piv * n + c];
                a[piv * n + c] = tmp;
            }
            const tb = b[col];
            b[col] = b[piv];
            b[piv] = tb;
        }

        const diag = a[col * n + col];
        for ((col + 1)..n) |r| {
            const fac = a[r * n + col] / diag;
            if (fac == 0.0) continue;
            a[r * n + col] = 0.0;
            const vfac = Vec2{ fac, fac };
            var c = col + 1;
            while (c + 1 < n) : (c += 2) {
                const vr = Vec2{ a[r * n + c], a[r * n + c + 1] };
                const vp = Vec2{ a[col * n + c], a[col * n + c + 1] };
                const res = vr - vfac * vp;
                a[r * n + c] = res[0];
                a[r * n + c + 1] = res[1];
            }
            if (c < n) {
                a[r * n + c] -= fac * a[col * n + c];
            }
            b[r] -= fac * b[col];
        }
    }

    var i: usize = n;
    while (i > 0) {
        i -= 1;
        var s = b[i];
        for ((i + 1)..n) |c| {
            s -= a[i * n + c] * b[c];
        }
        b[i] = s / a[i * n + i];
    }
    return true;
}

pub const OrrSommerfeldResult = struct {
    re_modes: []f64,
    im_modes: []f64,
    spectral_decay: f64,
    centerline_re: f64,
    centerline_im: f64,
};

pub fn solveOrrSommerfeld(
    alloc: std.mem.Allocator,
    sp: *const ChebyshevSpace,
    reynolds: f64,
    alpha: f64,
    cr: f64,
    ci: f64,
) !OrrSommerfeldResult {
    const m = sp.m;
    const dim = 2 * m;

    const a_mat = try alloc.alloc(f64, dim * dim);
    const rhs = try alloc.alloc(f64, dim);
    const u_modes = try alloc.alloc(f64, m);
    const m_u = try alloc.alloc(f64, m * m);
    const l2 = try alloc.alloc(f64, m * m);
    const l4 = try alloc.alloc(f64, m * m);
    const u_l2 = try alloc.alloc(f64, m * m);

    @memset(a_mat, 0.0);
    @memset(rhs, 0.0);
    @memset(u_modes, 0.0);

    // Poiseuille base flow U(x) = 1 - x^2 = 0.5*T0 - 0.5*T2, U''(x) = -2*T0
    u_modes[0] = 0.5;
    if (m > 2) u_modes[2] = -0.5;
    sp.buildProductMatrix(u_modes, m_u);

    const a2 = alpha * alpha;
    // L2 = D2 - alpha^2 * I
    for (0..m) |i| {
        for (0..m) |j| {
            l2[i * m + j] = sp.d2[i * m + j] - (if (i == j) a2 else 0.0);
        }
    }
    // L4 = L2 * L2 = (D2 - alpha^2 I)^2
    matMul(m, l2, l2, l4);
    // U_L2 = M_U * L2
    matMul(m, m_u, l2, u_l2);

    // Operator: L_re + i L_im where
    // L_re = L4 - alpha * Re * ci * L2
    // L_im = -alpha * Re * (U_L2 - cr * L2 + 2 * I)
    const ar = alpha * reynolds;
    const tau_rows = m - 4;
    for (0..tau_rows) |r| {
        for (0..m) |c| {
            const idx = r * m + c;
            const re_op = l4[idx] - ar * ci * l2[idx];
            const diag_u2: f64 = if (r == c) 2.0 else 0.0;
            const im_op = -ar * (u_l2[idx] - cr * l2[idx] + diag_u2);

            // Real equation row r
            a_mat[r * dim + c] = re_op;
            a_mat[r * dim + (m + c)] = -im_op;
            // Imag equation row m + r
            a_mat[(m + r) * dim + c] = im_op;
            a_mat[(m + r) * dim + (m + c)] = re_op;
        }
    }

    // Smooth forcing on low modes: f(x) = T0 + 0.35 * T1 - 0.25 * T2 (imag: 0.2 * T1)
    rhs[0] = 1.0;
    rhs[1] = 0.35;
    if (tau_rows > 2) rhs[2] = -0.25;
    rhs[m + 1] = 0.20;

    // 4 Tau boundary rows per component: phi(1)=0, phi(-1)=0, phi'(1)=0, phi'(-1)=0
    for (0..m) |k| {
        const kf: f64 = @floatFromInt(k);
        const sgn: f64 = if ((k & 1) == 0) 1.0 else -1.0;
        const k2 = kf * kf;
        const r0 = m - 4;
        const r1 = m - 3;
        const r2 = m - 2;
        const r3 = m - 1;

        a_mat[r0 * dim + k] = 1.0;
        a_mat[r1 * dim + k] = sgn;
        a_mat[r2 * dim + k] = k2;
        a_mat[r3 * dim + k] = -sgn * k2;

        a_mat[(m + r0) * dim + (m + k)] = 1.0;
        a_mat[(m + r1) * dim + (m + k)] = sgn;
        a_mat[(m + r2) * dim + (m + k)] = k2;
        a_mat[(m + r3) * dim + (m + k)] = -sgn * k2;
    }

    _ = solveLinearSystem(dim, a_mat, rhs);

    const re_modes = try alloc.alloc(f64, m);
    const im_modes = try alloc.alloc(f64, m);
    @memcpy(re_modes, rhs[0..m]);
    @memcpy(im_modes, rhs[m .. 2 * m]);

    // Evaluate centerline value phi(0) = sum (-1)^k * phi_{2k}
    var cre: f64 = 0.0;
    var cim: f64 = 0.0;
    var k: usize = 0;
    while (k < m) : (k += 2) {
        const sgn: f64 = if (((k / 2) & 1) == 0) 1.0 else -1.0;
        cre += sgn * re_modes[k];
        cim += sgn * im_modes[k];
    }

    const low_mag = @sqrt(re_modes[0] * re_modes[0] + im_modes[0] * im_modes[0]) + 1e-18;
    const hi_mag = @sqrt(re_modes[m - 5] * re_modes[m - 5] + im_modes[m - 5] * im_modes[m - 5]);

    return .{
        .re_modes = re_modes,
        .im_modes = im_modes,
        .spectral_decay = hi_mag / low_mag,
        .centerline_re = cre,
        .centerline_im = cim,
    };
}

pub const BratuResult = struct {
    modes: []f64,
    iters: u32,
    final_res: f64,
    midpoint_u: f64,
};

pub fn solveBratuNonlinear(
    alloc: std.mem.Allocator,
    sp: *const ChebyshevSpace,
    lambda: f64,
) !BratuResult {
    // Solves u'' + lambda * exp(u) = 0, u(+-1) = 0 via Newton-Kantorovich Chebyshev-Tau
    const m = sp.m;
    const u = try alloc.alloc(f64, m);
    const u_nodes = try alloc.alloc(f64, m);
    const exp_nodes = try alloc.alloc(f64, m);
    const exp_modes = try alloc.alloc(f64, m);
    const d2u = try alloc.alloc(f64, m);
    const m_exp = try alloc.alloc(f64, m * m);
    const jac = try alloc.alloc(f64, m * m);
    const res = try alloc.alloc(f64, m);

    @memset(u, 0.0);
    // Parabolic initial guess u0(x) = 0.25 * (1 - x^2)
    u[0] = 0.125;
    if (m > 2) u[2] = -0.125;

    var iters: u32 = 0;
    var final_res: f64 = 1.0;

    for (0..20) |_| {
        iters += 1;
        sp.evalAtNodes(u, u_nodes);
        for (0..m) |j| {
            exp_nodes[j] = @exp(u_nodes[j]);
        }
        sp.projectToModes(exp_nodes, exp_modes);
        matVec(m, sp.d2, u, d2u);
        sp.buildProductMatrix(exp_modes, m_exp);

        // Residual F(u) = D2*u + lambda*exp(u) on rows 0..m-3; Tau BCs on m-2, m-1
        for (0..(m - 2)) |r| {
            res[r] = -(d2u[r] + lambda * exp_modes[r]);
            for (0..m) |c| {
                jac[r * m + c] = sp.d2[r * m + c] + lambda * m_exp[r * m + c];
            }
        }

        // BCs: u(1)=0, u(-1)=0
        var bc_p: f64 = 0.0;
        var bc_m: f64 = 0.0;
        for (0..m) |k| {
            const sgn: f64 = if ((k & 1) == 0) 1.0 else -1.0;
            bc_p += u[k];
            bc_m += sgn * u[k];
            jac[(m - 2) * m + k] = 1.0;
            jac[(m - 1) * m + k] = sgn;
        }
        res[m - 2] = -bc_p;
        res[m - 1] = -bc_m;

        var res_norm: f64 = 0.0;
        for (0..m) |i| {
            const v = @abs(res[i]);
            if (v > res_norm) res_norm = v;
        }
        final_res = res_norm;
        if (res_norm < 1e-13) break;

        if (!solveLinearSystem(m, jac, res)) break;

        var step_norm: f64 = 0.0;
        for (0..m) |i| {
            u[i] += res[i];
            const v = @abs(res[i]);
            if (v > step_norm) step_norm = v;
        }
        if (step_norm < 1e-13) break;
    }

    var mid: f64 = 0.0;
    var k: usize = 0;
    while (k < m) : (k += 2) {
        const sgn: f64 = if (((k / 2) & 1) == 0) 1.0 else -1.0;
        mid += sgn * u[k];
    }

    return .{
        .modes = u,
        .iters = iters,
        .final_res = final_res,
        .midpoint_u = mid,
    };
}
