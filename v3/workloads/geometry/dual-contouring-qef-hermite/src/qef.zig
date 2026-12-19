const std = @import("std");
const sdf = @import("sdf.zig");

pub const QefData = extern struct {
    // Symmetric 3x3 A^T A: (00, 01, 02, 11, 12, 22)
    ata: [6]f32 align(16),
    // A^T b
    atb: [3]f32,
    // b^T b
    btb: f32,
    // Sum of sample positions
    mass_sum: [3]f32,
    // Number of samples
    count: u32,

    pub fn initZero() QefData {
        return .{
            .ata = .{ 0, 0, 0, 0, 0, 0 },
            .atb = .{ 0, 0, 0 },
            .btb = 0,
            .mass_sum = .{ 0, 0, 0 },
            .count = 0,
        };
    }

    pub fn merge(self: *QefData, o: QefData) void {
        for (0..6) |i| self.ata[i] += o.ata[i];
        for (0..3) |i| {
            self.atb[i] += o.atb[i];
            self.mass_sum[i] += o.mass_sum[i];
        }
        self.btb += o.btb;
        self.count += o.count;
    }

    pub fn evaluateResidual(self: QefData, p: sdf.Vec3) f32 {
        // p^T (A^T A) p - 2 p^T (A^T b) + b^T b
        const x = p.x;
        const y = p.y;
        const z = p.z;
        const q = self.ata[0] * x * x +
            2.0 * self.ata[1] * x * y +
            2.0 * self.ata[2] * x * z +
            self.ata[3] * y * y +
            2.0 * self.ata[4] * y * z +
            self.ata[5] * z * z -
            2.0 * (self.atb[0] * x + self.atb[1] * y + self.atb[2] * z) +
            self.btb;
        return @max(q, 0.0);
    }

    /// 3x3 Symmetric Jacobi Eigenvalue / SVD Pseudoinverse QEF Solver
    /// Truncates singular values lambda_i < tol * lambda_max to prevent ill-conditioned blowup
    pub fn solve(self: QefData, cell_min: sdf.Vec3, cell_max: sdf.Vec3) struct { pos: sdf.Vec3, err: f32 } {
        if (self.count == 0) {
            const c = cell_min.add(cell_max).scale(0.5);
            return .{ .pos = c, .err = 0.0 };
        }
        const inv_n = 1.0 / @as(f32, @floatFromInt(self.count));
        const mass_pt = sdf.Vec3{
            .x = self.mass_sum[0] * inv_n,
            .y = self.mass_sum[1] * inv_n,
            .z = self.mass_sum[2] * inv_n,
        };

        // Diagonalize A^T A via cyclic Jacobi rotations: A = V * D * V^T
        var m = [3][3]f32{
            .{ self.ata[0], self.ata[1], self.ata[2] },
            .{ self.ata[1], self.ata[3], self.ata[4] },
            .{ self.ata[2], self.ata[4], self.ata[5] },
        };
        var v = [3][3]f32{
            .{ 1, 0, 0 },
            .{ 0, 1, 0 },
            .{ 0, 0, 1 },
        };

        var sweep: u32 = 0;
        while (sweep < 15) : (sweep += 1) {
            inline for (.{ .{ 0, 1 }, .{ 0, 2 }, .{ 1, 2 } }) |pair| {
                const p = pair[0];
                const q = pair[1];
                const mpq = m[p][q];
                if (@abs(mpq) > 1.0e-10) {
                    const tau = (m[q][q] - m[p][p]) / (2.0 * mpq);
                    const t = if (tau >= 0.0)
                        1.0 / (tau + @sqrt(1.0 + tau * tau))
                    else
                        -1.0 / (-tau + @sqrt(1.0 + tau * tau));
                    const c = 1.0 / @sqrt(1.0 + t * t);
                    const s = t * c;

                    const mpp = m[p][p];
                    const mqq = m[q][q];
                    m[p][p] = mpp - t * mpq;
                    m[q][q] = mqq + t * mpq;
                    m[p][q] = 0.0;
                    m[q][p] = 0.0;

                    for (0..3) |r| {
                        if (r != p and r != q) {
                            const mrp = m[r][p];
                            const mrq = m[r][q];
                            m[r][p] = c * mrp - s * mrq;
                            m[p][r] = m[r][p];
                            m[r][q] = s * mrp + c * mrq;
                            m[q][r] = m[r][q];
                        }
                    }

                    for (0..3) |r| {
                        const vrp = v[r][p];
                        const vrq = v[r][q];
                        v[r][p] = c * vrp - s * vrq;
                        v[r][q] = s * vrp + c * vrq;
                    }
                }
            }
        }

        // Shift right-hand side around mass point: rhs = A^T b - (A^T A) * mass_pt
        const ata_mass = [3]f32{
            self.ata[0] * mass_pt.x + self.ata[1] * mass_pt.y + self.ata[2] * mass_pt.z,
            self.ata[1] * mass_pt.x + self.ata[3] * mass_pt.y + self.ata[4] * mass_pt.z,
            self.ata[2] * mass_pt.x + self.ata[4] * mass_pt.y + self.ata[5] * mass_pt.z,
        };
        const rhs = [3]f32{
            self.atb[0] - ata_mass[0],
            self.atb[1] - ata_mass[1],
            self.atb[2] - ata_mass[2],
        };

        const lam_max = @max(@abs(m[0][0]), @max(@abs(m[1][1]), @abs(m[2][2])));
        const svd_tol = @max(1.0e-4 * lam_max, 1.0e-6);

        var delta = [3]f32{ 0, 0, 0 };
        for (0..3) |k| {
            const lam = m[k][k];
            if (@abs(lam) >= svd_tol) {
                const proj = v[0][k] * rhs[0] + v[1][k] * rhs[1] + v[2][k] * rhs[2];
                const coeff = proj / lam;
                delta[0] += coeff * v[0][k];
                delta[1] += coeff * v[1][k];
                delta[2] += coeff * v[2][k];
            }
        }

        var sol = sdf.Vec3{
            .x = mass_pt.x + delta[0],
            .y = mass_pt.y + delta[1],
            .z = mass_pt.z + delta[2],
        };

        // Clamp to expanded cell bounds; if severely outside, fall back to mass point
        const pad: f32 = 0.05 * (cell_max.x - cell_min.x);
        if (sol.x < cell_min.x - pad or sol.x > cell_max.x + pad or
            sol.y < cell_min.y - pad or sol.y > cell_max.y + pad or
            sol.z < cell_min.z - pad or sol.z > cell_max.z + pad)
        {
            sol = .{
                .x = std.math.clamp(mass_pt.x, cell_min.x, cell_max.x),
                .y = std.math.clamp(mass_pt.y, cell_min.y, cell_max.y),
                .z = std.math.clamp(mass_pt.z, cell_min.z, cell_max.z),
            };
        }

        return .{ .pos = sol, .err = self.evaluateResidual(sol) };
    }
};
