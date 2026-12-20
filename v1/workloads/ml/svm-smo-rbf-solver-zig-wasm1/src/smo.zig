const std = @import("std");
const dataset = @import("dataset.zig");
const kc = @import("kernel_cache.zig");

pub const SmoResult = struct {
    iterations: u32,
    support_vectors: u32,
    bounded_sv: u32,
    bias: f32,
    dual_obj: f32,
    kkt_violation: f32,
    cache_hits: u64,
    cache_misses: u64,
};

pub const SmoSolver = struct {
    alpha: [dataset.N_TRAIN]f32,
    grad: [dataset.N_TRAIN]f32, // G_i = sum_j alpha_j y_i y_j K(i, j) - 1
    c_reg: f32,
    gamma: f32,
    tol: f32,
    bias: f32,
    cache: kc.KernelCache,

    pub fn initInPlace(
        self: *SmoSolver,
        ds: *const dataset.Dataset,
        c_reg: f32,
        gamma: f32,
        tol: f32,
    ) void {
        @memset(&self.alpha, 0.0);
        @memset(&self.grad, -1.0);
        self.c_reg = c_reg;
        self.gamma = gamma;
        self.tol = tol;
        self.bias = 0.0;
        self.cache.initInPlace(&ds.x_train, gamma);
    }

    /// Solves the dual SVM quadratic program using Fan-Chen-Lin second-order working-set
    /// selection (LIBSVM SMO) with LRU kernel row caching.
    pub fn solve(self: *SmoSolver, ds: *const dataset.Dataset, max_iter: u32) SmoResult {
        const y = &ds.y_train;
        const n = dataset.N_TRAIN;
        const tau: f32 = 1e-8;

        var iter: u32 = 0;
        var last_violation: f32 = 0.0;

        while (iter < max_iter) : (iter += 1) {
            // 1. First-order selection of i maximizing -y_i * grad_i among I_up
            var i_sel: ?usize = null;
            var g_max: f32 = -1e30;
            for (0..n) |t| {
                const is_i_up = (y[t] > 0.0 and self.alpha[t] < self.c_reg) or
                    (y[t] < 0.0 and self.alpha[t] > 0.0);
                if (is_i_up) {
                    const obj_grad = -y[t] * self.grad[t];
                    if (obj_grad >= g_max) {
                        g_max = obj_grad;
                        i_sel = t;
                    }
                }
            }
            const i = i_sel orelse break;

            // Fetch kernel row Q_i
            const q_i = self.cache.getRow(i);

            // 2. Second-order selection of j minimizing quadratic subproblem
            var j_sel: ?usize = null;
            var g_min: f32 = 1e30;
            var obj_diff_min: f32 = 1e30;

            for (0..n) |t| {
                const is_j_low = (y[t] > 0.0 and self.alpha[t] > 0.0) or
                    (y[t] < 0.0 and self.alpha[t] < self.c_reg);
                if (!is_j_low) continue;

                const grad_diff = g_max + y[t] * self.grad[t];
                const neg_yg = -y[t] * self.grad[t];
                if (neg_yg <= g_min) g_min = neg_yg;

                if (grad_diff > 0.0) {
                    // Q_ii + Q_jj - 2 y_i y_j K_ij = 2 - 2 * K_ij (since K_ii = K_jj = 1 for RBF)
                    var quad_coef = 2.0 - 2.0 * q_i[t];
                    if (quad_coef <= 0.0) quad_coef = tau;
                    const obj_diff = -(grad_diff * grad_diff) / quad_coef;
                    if (obj_diff <= obj_diff_min) {
                        obj_diff_min = obj_diff;
                        j_sel = t;
                    }
                }
            }

            last_violation = g_max - g_min;
            if (last_violation < self.tol) break;
            const j = j_sel orelse break;

            const q_j = self.cache.getRow(j);

            // 3. Analytic 2-variable update
            var quad_coef = 2.0 - 2.0 * q_i[j];
            if (quad_coef <= 0.0) quad_coef = tau;

            const old_ai = self.alpha[i];
            const old_aj = self.alpha[j];

            if (y[i] != y[j]) {
                const delta = (-self.grad[i] - self.grad[j]) / quad_coef;
                const diff = old_ai - old_aj;
                var new_ai = old_ai + delta;
                var new_aj = old_aj + delta;

                if (diff > 0.0) {
                    if (new_aj < 0.0) {
                        new_aj = 0.0;
                        new_ai = diff;
                    }
                } else {
                    if (new_ai < 0.0) {
                        new_ai = 0.0;
                        new_aj = -diff;
                    }
                }
                if (diff > 0.0) {
                    if (new_ai > self.c_reg) {
                        new_ai = self.c_reg;
                        new_aj = self.c_reg - diff;
                    }
                } else {
                    if (new_aj > self.c_reg) {
                        new_aj = self.c_reg;
                        new_ai = self.c_reg + diff;
                    }
                }
                self.alpha[i] = std.math.clamp(new_ai, 0.0, self.c_reg);
                self.alpha[j] = std.math.clamp(new_aj, 0.0, self.c_reg);
            } else {
                const delta = (self.grad[i] - self.grad[j]) / quad_coef;
                const sum = old_ai + old_aj;
                var new_ai = old_ai - delta;
                var new_aj = old_aj + delta;

                if (sum > self.c_reg) {
                    if (new_ai > self.c_reg) {
                        new_ai = self.c_reg;
                        new_aj = sum - self.c_reg;
                    }
                } else {
                    if (new_aj < 0.0) {
                        new_aj = 0.0;
                        new_ai = sum;
                    }
                }
                if (sum > self.c_reg) {
                    if (new_aj > self.c_reg) {
                        new_aj = self.c_reg;
                        new_ai = sum - self.c_reg;
                    }
                } else {
                    if (new_ai < 0.0) {
                        new_ai = 0.0;
                        new_aj = sum;
                    }
                }
                self.alpha[i] = std.math.clamp(new_ai, 0.0, self.c_reg);
                self.alpha[j] = std.math.clamp(new_aj, 0.0, self.c_reg);
            }

            // 4. Update gradient cache G_t += delta_ai * y_i * y_t * K_it + delta_aj * y_j * y_t * K_jt
            const d_ai = self.alpha[i] - old_ai;
            const d_aj = self.alpha[j] - old_aj;
            const yidai = y[i] * d_ai;
            const yjdaj = y[j] * d_aj;

            var t: usize = 0;
            while (t < n) : (t += 4) {
                const vy = @Vector(4, f32){ y[t], y[t + 1], y[t + 2], y[t + 3] };
                const vqi = @Vector(4, f32){ q_i[t], q_i[t + 1], q_i[t + 2], q_i[t + 3] };
                const vqj = @Vector(4, f32){ q_j[t], q_j[t + 1], q_j[t + 2], q_j[t + 3] };
                const vg = @Vector(4, f32){ self.grad[t], self.grad[t + 1], self.grad[t + 2], self.grad[t + 3] };
                const upd = vg + vy * (vqi * @as(@Vector(4, f32), @splat(yidai)) + vqj * @as(@Vector(4, f32), @splat(yjdaj)));
                inline for (0..4) |lane| {
                    self.grad[t + lane] = upd[lane];
                }
            }
        }

        // 5. Compute bias rho/b from KKT conditions on free support vectors
        var nr_free: u32 = 0;
        var sum_free: f32 = 0.0;
        var ub: f32 = 1e30;
        var lb: f32 = -1e30;
        var sv_count: u32 = 0;
        var bsv_count: u32 = 0;
        var dual_obj: f32 = 0.0;

        for (0..n) |t| {
            if (self.alpha[t] > 1e-7) {
                sv_count += 1;
                if (self.alpha[t] >= self.c_reg - 1e-7) bsv_count += 1;
            }
            // Dual objective: 0.5 * sum_t alpha_t * (G_t - 1)
            dual_obj += self.alpha[t] * (self.grad[t] - 1.0);

            const yg = y[t] * self.grad[t];
            if (self.alpha[t] >= self.c_reg - 1e-7) {
                if (y[t] < 0.0) {
                    if (yg < ub) ub = yg;
                } else {
                    if (yg > lb) lb = yg;
                }
            } else if (self.alpha[t] <= 1e-7) {
                if (y[t] < 0.0) {
                    if (yg > lb) lb = yg;
                } else {
                    if (yg < ub) ub = yg;
                }
            } else {
                nr_free += 1;
                sum_free += yg;
            }
        }
        dual_obj *= 0.5;
        const rho = if (nr_free > 0) sum_free / @as(f32, @floatFromInt(nr_free)) else 0.5 * (ub + lb);
        self.bias = -rho;

        return .{
            .iterations = iter,
            .support_vectors = sv_count,
            .bounded_sv = bsv_count,
            .bias = self.bias,
            .dual_obj = dual_obj,
            .kkt_violation = last_violation,
            .cache_hits = self.cache.hits,
            .cache_misses = self.cache.misses,
        };
    }

    pub fn decisionValue(self: *const SmoSolver, ds: *const dataset.Dataset, x: *const dataset.Vec16) f32 {
        var sum: f32 = self.bias;
        const neg_gamma = -self.gamma;
        for (0..dataset.N_TRAIN) |i| {
            const a = self.alpha[i];
            if (a > 1e-7) {
                const d2 = kc.sqDistSimd(x, &ds.x_train[i]);
                sum += a * ds.y_train[i] * @exp(neg_gamma * d2);
            }
        }
        return sum;
    }
};
