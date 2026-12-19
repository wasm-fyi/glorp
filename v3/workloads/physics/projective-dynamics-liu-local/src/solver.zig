const std = @import("std");
const svd3 = @import("svd3.zig");
const mesh_mod = @import("mesh.zig");
const chol_mod = @import("cholesky.zig");

const Mat3 = svd3.Mat3;
const TetMesh = mesh_mod.TetMesh;
const SparseCholesky = chol_mod.SparseCholesky;
const Vec4d = mesh_mod.Vec4d;

pub const StepDiagnostics = struct {
    elastic_energy: f64,
    kinetic_energy: f64,
    min_det_f: f64,
    max_det_f: f64,
    tip_deflection_y: f64,
    tip_twist_z: f64,
};

pub const ProjectiveDynamicsSolver = struct {
    dt: f64,
    pin_weight: f64,
    floor_y: f64,
    floor_penalty: f64,
    sigma_min: f64,
    sigma_max: f64,
    vol_weight: f64,
    chebyshev_rho: f64,
    damping: f64,
    cholesky: SparseCholesky,
    inertial_rhs: []Vec4d,
    rhs: []Vec4d,
    q_prev: []Vec4d,
    q_curr: []Vec4d,
    q_next: []Vec4d,
    q_old_step: []Vec4d,

    pub fn init(allocator: std.mem.Allocator, mesh: *const TetMesh, dt: f64) !ProjectiveDynamicsSolver {
        const pin_weight: f64 = 1.0e5;
        const floor_penalty: f64 = 180.0;
        const chol = try SparseCholesky.buildAndFactor(allocator, mesh, dt, pin_weight, floor_penalty);

        const n = mesh.num_verts;
        return .{
            .dt = dt,
            .pin_weight = pin_weight,
            .floor_y = -1.15,
            .floor_penalty = floor_penalty,
            .sigma_min = 0.68,
            .sigma_max = 1.42,
            .vol_weight = 0.45,
            .chebyshev_rho = 0.935,
            .damping = 0.992,
            .cholesky = chol,
            .inertial_rhs = try allocator.alloc(Vec4d, n),
            .rhs = try allocator.alloc(Vec4d, n),
            .q_prev = try allocator.alloc(Vec4d, n),
            .q_curr = try allocator.alloc(Vec4d, n),
            .q_next = try allocator.alloc(Vec4d, n),
            .q_old_step = try allocator.alloc(Vec4d, n),
        };
    }

    /// Advances the nonlinear elastic tetrahedral mesh by one huge implicit timestep `dt`
    /// using Liu-Bouaziz Local-Global Projective Dynamics with Chebyshev acceleration.
    pub fn step(self: *ProjectiveDynamicsSolver, mesh: *TetMesh, step_idx: usize, local_global_iters: usize) StepDiagnostics {
        const n = mesh.num_verts;
        const h = self.dt;
        const inv_h2 = 1.0 / (h * h);
        const h_vec: Vec4d = @splat(h);
        const h2_vec: Vec4d = @splat(h * h);

        // Save q_n and build inertial prediction s_n = q_n + h*v_n + h^2 * M^-1 * f_ext
        const t_sec = @as(f64, @floatFromInt(step_idx)) * h;
        const twist_torque = 6.5 * @sin(2.4 * t_sec + 0.35);
        const grav = Vec4d{ 0.0, -9.81, 0.0, 0.0 };

        for (0..n) |i| {
            const qn = mesh.pos[i];
            self.q_old_step[i] = qn;
            self.q_curr[i] = qn;
            self.q_prev[i] = qn;

            var acc_ext = grav;
            // Apply torsional + lateral excitation near the free cantilever tip (x > 2.4)
            if (mesh.rest_pos[i][0] > 2.4) {
                const ry = mesh.rest_pos[i][1];
                const rz = mesh.rest_pos[i][2];
                acc_ext += Vec4d{ 0.0, -twist_torque * rz, twist_torque * ry, 0.0 };
            }

            const s_n = qn + h_vec * mesh.vel[i] + h2_vec * acc_ext;
            const m_over_h2: Vec4d = @splat(mesh.mass[i] * inv_h2);
            self.inertial_rhs[i] = m_over_h2 * s_n;
        }

        // Local-Global alternating iterations with Wang (2015) Chebyshev acceleration
        var omega: f64 = 1.0;
        const rho2 = self.chebyshev_rho * self.chebyshev_rho;
        var last_elastic_energy: f64 = 0.0;
        var min_det_f: f64 = 1.0e9;
        var max_det_f: f64 = -1.0e9;

        for (0..local_global_iters) |iter| {
            // 1. Initialize RHS with momentum term + Dirichlet pin targets + floor contact projection
            for (0..n) |i| {
                var b_i = self.inertial_rhs[i];
                if (mesh.pinned[i]) {
                    const pw: Vec4d = @splat(self.pin_weight);
                    b_i = @mulAdd(Vec4d, pw, mesh.rest_pos[i], b_i);
                }
                // Ground-plane contact barrier projection: target y = max(q_y, floor_y)
                var contact_target = self.q_curr[i];
                if (contact_target[1] < self.floor_y) {
                    contact_target[1] = self.floor_y;
                }
                const fw: Vec4d = @splat(self.floor_penalty);
                b_i = @mulAdd(Vec4d, fw, contact_target, b_i);
                self.rhs[i] = b_i;
            }

            // 2. LOCAL STEP: per-tetrahedron 3x3 Signed SVD + elastic manifold projection
            var e_acc: f64 = 0.0;
            var cur_min_det: f64 = 1.0e9;
            var cur_max_det: f64 = -1.0e9;

            for (mesh.tets) |tet| {
                const ds = TetMesh.buildEdgeMatrix(self.q_curr, tet.v);
                const f = Mat3.mul(ds, tet.dm_inv);
                const proj = svd3.projectElasticTarget(f, self.sigma_min, self.sigma_max, self.vol_weight);
                e_acc += tet.weight * proj.energy;
                if (proj.det_f < cur_min_det) cur_min_det = proj.det_f;
                if (proj.det_f > cur_max_det) cur_max_det = proj.det_f;

                // Scatter w_e * G_e * P_e^T into 3D RHS vectors for the 4 vertices of the tet
                const p_mat = proj.target;
                const w = tet.weight;
                const col0 = Vec4d{ p_mat.c[0][0], p_mat.c[0][1], p_mat.c[0][2], 0.0 };
                const col1 = Vec4d{ p_mat.c[1][0], p_mat.c[1][1], p_mat.c[1][2], 0.0 };
                const col2 = Vec4d{ p_mat.c[2][0], p_mat.c[2][1], p_mat.c[2][2], 0.0 };

                inline for (0..4) |k| {
                    const g = tet.grad[k];
                    const w0: Vec4d = @splat(w * g[0]);
                    const w1: Vec4d = @splat(w * g[1]);
                    const w2: Vec4d = @splat(w * g[2]);
                    var r = self.rhs[tet.v[k]];
                    r = @mulAdd(Vec4d, w0, col0, r);
                    r = @mulAdd(Vec4d, w1, col1, r);
                    r = @mulAdd(Vec4d, w2, col2, r);
                    self.rhs[tet.v[k]] = r;
                }
            }
            last_elastic_energy = e_acc;
            min_det_f = cur_min_det;
            max_det_f = cur_max_det;

            // 3. GLOBAL STEP: Prefactored Sparse RCM Cholesky Back-Substitution
            self.cholesky.solve3D(self.rhs, self.q_next);

            // 4. Chebyshev semi-iterative acceleration
            if (iter < 4) {
                omega = 1.0;
            } else if (iter == 4) {
                omega = 2.0 / (2.0 - rho2);
            } else {
                omega = 4.0 / (4.0 - rho2 * omega);
            }

            if (iter >= 4) {
                const om: Vec4d = @splat(omega);
                for (0..n) |i| {
                    const next_acc = @mulAdd(Vec4d, om, self.q_next[i] - self.q_prev[i], self.q_prev[i]);
                    self.q_prev[i] = self.q_curr[i];
                    self.q_curr[i] = next_acc;
                }
            } else {
                for (0..n) |i| {
                    self.q_prev[i] = self.q_curr[i];
                    self.q_curr[i] = self.q_next[i];
                }
            }
        }

        // Implicit Euler velocity update with Rayleigh damping
        const inv_h_damp: Vec4d = @splat(self.damping / h);
        var ke: f64 = 0.0;
        var tip_y_sum: f64 = 0.0;
        var tip_z_sum: f64 = 0.0;
        var tip_cnt: f64 = 0.0;

        for (0..n) |i| {
            const q_new = self.q_curr[i];
            const v_new = (q_new - self.q_old_step[i]) * inv_h_damp;
            mesh.pos[i] = q_new;
            mesh.vel[i] = v_new;
            const v2 = v_new[0] * v_new[0] + v_new[1] * v_new[1] + v_new[2] * v_new[2];
            ke += 0.5 * mesh.mass[i] * v2;

            if (mesh.rest_pos[i][0] > 2.95) {
                tip_y_sum += q_new[1] - mesh.rest_pos[i][1];
                tip_z_sum += @abs(q_new[2] - mesh.rest_pos[i][2]);
                tip_cnt += 1.0;
            }
        }

        return .{
            .elastic_energy = last_elastic_energy,
            .kinetic_energy = ke,
            .min_det_f = min_det_f,
            .max_det_f = max_det_f,
            .tip_deflection_y = if (tip_cnt > 0.0) tip_y_sum / tip_cnt else 0.0,
            .tip_twist_z = if (tip_cnt > 0.0) tip_z_sum / tip_cnt else 0.0,
        };
    }
};
