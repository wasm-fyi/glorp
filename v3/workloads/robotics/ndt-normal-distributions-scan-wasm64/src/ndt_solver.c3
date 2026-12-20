module ndt_solver;
import math3d;
import voxel_grid;
import lidar_sim;

struct NdtParams
{
    double d1;
    double d2;
    double outlier_ratio;
}

struct NdtResult
{
    Pose6 pose;
    double score;
    int iterations;
    int valid_correspondences;
}

struct PoseDerivs
{
    double[9] r;
    double[9] drx;
    double[9] dry;
    double[9] drz;
    double[9] d2xx;
    double[9] d2xy;
    double[9] d2xz;
    double[9] d2yy;
    double[9] d2yz;
    double[9] d2zz;
}

/// Magnusson (2009) Eq. 6.7–6.8 Gaussian-mixture outlier-robust scoring constants.
/// Returns positive magnitude d1 > 0 and d2 > 0 so that cost = -d1 * exp(-0.5 * d2 * maha)
/// is minimized at exact scan alignment.
fn NdtParams compute_ndt_params(double resolution, double outlier_ratio)
{
    double c1 = 10.0 * (1.0 - outlier_ratio);
    double c2 = outlier_ratio / (resolution * resolution * resolution);
    double d1_mag = math3d::ln_d((c1 + c2) / c2);
    double inner = math3d::ln_d((c1 * math3d::exp_d(-0.5) + c2) / c2) / d1_mag;
    double d2 = -2.0 * math3d::ln_d(inner);

    NdtParams p;
    p.d1 = d1_mag;
    p.d2 = d2;
    p.outlier_ratio = outlier_ratio;
    return p;
}

/// Precompute R(rx,ry,rz), 3 first-order rotation derivative matrices, and 6 second-order
/// rotation derivative matrices once per pose evaluation.
fn void compute_pose_derivs(Pose6 pose, PoseDerivs* d)
{
    double sin_x, cos_x, sin_y, cos_y, sin_z, cos_z;
    math3d::sincos_d(pose.rx, &sin_x, &cos_x);
    math3d::sincos_d(pose.ry, &sin_y, &cos_y);
    math3d::sincos_d(pose.rz, &sin_z, &cos_z);

    // R = Rz * Ry * Rx
    d.r[0] = cos_z * cos_y;  d.r[1] = cos_z * sin_y * sin_x - sin_z * cos_x;  d.r[2] = cos_z * sin_y * cos_x + sin_z * sin_x;
    d.r[3] = sin_z * cos_y;  d.r[4] = sin_z * sin_y * sin_x + cos_z * cos_x;  d.r[5] = sin_z * sin_y * cos_x - cos_z * sin_x;
    d.r[6] = -sin_y;         d.r[7] = cos_y * sin_x;                          d.r[8] = cos_y * cos_x;

    // dR/drx
    d.drx[0] = 0.0;  d.drx[1] = cos_z * sin_y * cos_x + sin_z * sin_x;  d.drx[2] = -cos_z * sin_y * sin_x + sin_z * cos_x;
    d.drx[3] = 0.0;  d.drx[4] = sin_z * sin_y * cos_x - cos_z * sin_x;  d.drx[5] = -sin_z * sin_y * sin_x - cos_z * cos_x;
    d.drx[6] = 0.0;  d.drx[7] = cos_y * cos_x;                          d.drx[8] = -cos_y * sin_x;

    // dR/dry
    d.dry[0] = -cos_z * sin_y;  d.dry[1] = cos_z * cos_y * sin_x;  d.dry[2] = cos_z * cos_y * cos_x;
    d.dry[3] = -sin_z * sin_y;  d.dry[4] = sin_z * cos_y * sin_x;  d.dry[5] = sin_z * cos_y * cos_x;
    d.dry[6] = -cos_y;          d.dry[7] = -sin_y * sin_x;         d.dry[8] = -sin_y * cos_x;

    // dR/drz
    d.drz[0] = -sin_z * cos_y;  d.drz[1] = -sin_z * sin_y * sin_x - cos_z * cos_x;  d.drz[2] = -sin_z * sin_y * cos_x + cos_z * sin_x;
    d.drz[3] =  cos_z * cos_y;  d.drz[4] =  cos_z * sin_y * sin_x - sin_z * cos_x;  d.drz[5] =  cos_z * sin_y * cos_x + sin_z * sin_x;
    d.drz[6] = 0.0;             d.drz[7] = 0.0;                                     d.drz[8] = 0.0;

    // d2R/drx2
    d.d2xx[0] = 0.0;  d.d2xx[1] = -cos_z * sin_y * sin_x + sin_z * cos_x;  d.d2xx[2] = -cos_z * sin_y * cos_x - sin_z * sin_x;
    d.d2xx[3] = 0.0;  d.d2xx[4] = -sin_z * sin_y * sin_x - cos_z * cos_x;  d.d2xx[5] = -sin_z * sin_y * cos_x + cos_z * sin_x;
    d.d2xx[6] = 0.0;  d.d2xx[7] = -cos_y * sin_x;                          d.d2xx[8] = -cos_y * cos_x;

    // d2R/drx dry
    d.d2xy[0] = 0.0;  d.d2xy[1] = cos_z * cos_y * cos_x;  d.d2xy[2] = -cos_z * cos_y * sin_x;
    d.d2xy[3] = 0.0;  d.d2xy[4] = sin_z * cos_y * cos_x;  d.d2xy[5] = -sin_z * cos_y * sin_x;
    d.d2xy[6] = 0.0;  d.d2xy[7] = -sin_y * cos_x;         d.d2xy[8] =  sin_y * sin_x;

    // d2R/drx drz
    d.d2xz[0] = 0.0;  d.d2xz[1] = -sin_z * sin_y * cos_x + cos_z * sin_x;  d.d2xz[2] =  sin_z * sin_y * sin_x + cos_z * cos_x;
    d.d2xz[3] = 0.0;  d.d2xz[4] =  cos_z * sin_y * cos_x + sin_z * sin_x;  d.d2xz[5] = -cos_z * sin_y * sin_x + sin_z * cos_x;
    d.d2xz[6] = 0.0;  d.d2xz[7] = 0.0;                                     d.d2xz[8] = 0.0;

    // d2R/dry2
    d.d2yy[0] = -cos_z * cos_y;  d.d2yy[1] = -cos_z * sin_y * sin_x;  d.d2yy[2] = -cos_z * sin_y * cos_x;
    d.d2yy[3] = -sin_z * cos_y;  d.d2yy[4] = -sin_z * sin_y * sin_x;  d.d2yy[5] = -sin_z * sin_y * cos_x;
    d.d2yy[6] =  sin_y;          d.d2yy[7] = -cos_y * sin_x;          d.d2yy[8] = -cos_y * cos_x;

    // d2R/dry drz
    d.d2yz[0] =  sin_z * sin_y;  d.d2yz[1] = -sin_z * cos_y * sin_x;  d.d2yz[2] = -sin_z * cos_y * cos_x;
    d.d2yz[3] = -cos_z * sin_y;  d.d2yz[4] =  cos_z * cos_y * sin_x;  d.d2yz[5] =  cos_z * cos_y * cos_x;
    d.d2yz[6] = 0.0;             d.d2yz[7] = 0.0;                     d.d2yz[8] = 0.0;

    // d2R/drz2
    d.d2zz[0] = -cos_z * cos_y;  d.d2zz[1] = -cos_z * sin_y * sin_x + sin_z * cos_x;  d.d2zz[2] = -cos_z * sin_y * cos_x - sin_z * sin_x;
    d.d2zz[3] = -sin_z * cos_y;  d.d2zz[4] = -sin_z * sin_y * sin_x - cos_z * cos_x;  d.d2zz[5] = -sin_z * sin_y * cos_x + cos_z * sin_x;
    d.d2zz[6] = 0.0;             d.d2zz[7] = 0.0;                                     d.d2zz[8] = 0.0;
}

fn float[<4>] mul_m3_pt_f4(double* m, double x, double y, double z) @inline
{
    float[<4>] res = {
        (float)(m[0] * x + m[1] * y + m[2] * z),
        (float)(m[3] * x + m[4] * y + m[5] * z),
        (float)(m[6] * x + m[7] * y + m[8] * z),
        0.0f
    };
    return res;
}

/// Evaluate only the NDT objective function f(p) (negative score) for line search.
fn double eval_ndt_cost(
    VoxelGrid* grid,
    Point3* scan,
    int n_pts,
    Pose6 pose,
    NdtParams params
)
{
    double[9] rot;
    lidar_sim::euler_to_mat3(pose.rx, pose.ry, pose.rz, &rot[0]);

    double cost = 0.0;
    double inv_res = grid.inv_res;
    double half_d2 = 0.5 * params.d2;

    for (int i = 0; i < n_pts; i++)
    {
        double px = scan[i].x;
        double py = scan[i].y;
        double pz = scan[i].z;

        double tx = rot[0] * px + rot[1] * py + rot[2] * pz + pose.tx;
        double ty = rot[3] * px + rot[4] * py + rot[5] * pz + pose.ty;
        double tz = rot[6] * px + rot[7] * py + rot[8] * pz + pose.tz;

        // 2x2x2 overlapping neighbor voxel lookup (smooth cell transitions)
        int bx = math3d::floor_i(tx * inv_res - 0.5);
        int by = math3d::floor_i(ty * inv_res - 0.5);
        int bz = math3d::floor_i(tz * inv_res - 0.5);

        float[<4>] pt_f = { (float)tx, (float)ty, (float)tz, 0.0f };

        for (int dz = 0; dz <= 1; dz++)
        {
            for (int dy = 0; dy <= 1; dy++)
            {
                for (int dx = 0; dx <= 1; dx++)
                {
                    NdtVoxel* v = voxel_grid::grid_lookup(grid, bx + dx, by + dy, bz + dz);
                    if (v == null) continue;

                    float[<4>] q = pt_f - v.mean_f;
                    float[<4>] iq = math3d::mat3_mul_f4(v.ic0_f, v.ic1_f, v.ic2_f, q);
                    double maha = (double)math3d::dot3_f4(q, iq);
                    if (maha > 24.0) continue;

                    double e_val = math3d::exp_d(-half_d2 * maha);
                    cost -= params.d1 * e_val;
                }
            }
        }
    }
    return cost;
}

/// Evaluate NDT objective cost, analytical 6D gradient g[6], and 6x6 Hessian h[36]
/// using SIMD128 vector operations for Mahalanobis forms and Jacobian projections.
fn double eval_ndt_derivatives(
    VoxelGrid* grid,
    Point3* scan,
    int n_pts,
    Pose6 pose,
    NdtParams params,
    double* grad,
    double* hess,
    int* out_corr
)
{
    PoseDerivs pd;
    compute_pose_derivs(pose, &pd);

    for (int i = 0; i < 6; i++) grad[i] = 0.0;
    for (int i = 0; i < 36; i++) hess[i] = 0.0;

    double cost = 0.0;
    int corr = 0;
    double inv_res = grid.inv_res;
    double d1 = params.d1;
    double d2 = params.d2;
    double half_d2 = 0.5 * d2;

    // Constant translation Jacobian basis columns
    float[<4>] j0 = { 1.0f, 0.0f, 0.0f, 0.0f };
    float[<4>] j1 = { 0.0f, 1.0f, 0.0f, 0.0f };
    float[<4>] j2 = { 0.0f, 0.0f, 1.0f, 0.0f };

    for (int i = 0; i < n_pts; i++)
    {
        double px = scan[i].x;
        double py = scan[i].y;
        double pz = scan[i].z;

        double tx = pd.r[0] * px + pd.r[1] * py + pd.r[2] * pz + pose.tx;
        double ty = pd.r[3] * px + pd.r[4] * py + pd.r[5] * pz + pose.ty;
        double tz = pd.r[6] * px + pd.r[7] * py + pd.r[8] * pz + pose.tz;

        int bx = math3d::floor_i(tx * inv_res - 0.5);
        int by = math3d::floor_i(ty * inv_res - 0.5);
        int bz = math3d::floor_i(tz * inv_res - 0.5);

        float[<4>] pt_f = { (float)tx, (float)ty, (float)tz, 0.0f };

        // Per-point rotational Jacobian columns and second-order Hessian vectors
        float[<4>][6] jac;
        jac[0] = j0;
        jac[1] = j1;
        jac[2] = j2;
        jac[3] = mul_m3_pt_f4(&pd.drx[0], px, py, pz);
        jac[4] = mul_m3_pt_f4(&pd.dry[0], px, py, pz);
        jac[5] = mul_m3_pt_f4(&pd.drz[0], px, py, pz);

        float[<4>] h_xx = mul_m3_pt_f4(&pd.d2xx[0], px, py, pz);
        float[<4>] h_xy = mul_m3_pt_f4(&pd.d2xy[0], px, py, pz);
        float[<4>] h_xz = mul_m3_pt_f4(&pd.d2xz[0], px, py, pz);
        float[<4>] h_yy = mul_m3_pt_f4(&pd.d2yy[0], px, py, pz);
        float[<4>] h_yz = mul_m3_pt_f4(&pd.d2yz[0], px, py, pz);
        float[<4>] h_zz = mul_m3_pt_f4(&pd.d2zz[0], px, py, pz);

        for (int dz = 0; dz <= 1; dz++)
        {
            for (int dy = 0; dy <= 1; dy++)
            {
                for (int dx = 0; dx <= 1; dx++)
                {
                    NdtVoxel* v = voxel_grid::grid_lookup(grid, bx + dx, by + dy, bz + dz);
                    if (v == null) continue;

                    float[<4>] q = pt_f - v.mean_f;
                    float[<4>] iq = math3d::mat3_mul_f4(v.ic0_f, v.ic1_f, v.ic2_f, q);
                    double maha = (double)math3d::dot3_f4(q, iq);
                    if (maha > 24.0) continue;

                    double e_val = math3d::exp_d(-half_d2 * maha);
                    double w = d1 * d2 * e_val;
                    cost -= d1 * e_val;
                    corr++;

                    // Precompute Sigma^-1 * J_a and u_a = q^T * Sigma^-1 * J_a via SIMD128
                    float[<4>][6] ij;
                    double[6] u;
                    for (int a = 0; a < 6; a++)
                    {
                        ij[a] = math3d::mat3_mul_f4(v.ic0_f, v.ic1_f, v.ic2_f, jac[a]);
                        u[a] = (double)math3d::dot3_f4(q, ij[a]);
                        grad[a] += w * u[a];
                    }

                    // Accumulate upper triangle of exact 6x6 NDT Hessian
                    for (int a = 0; a < 6; a++)
                    {
                        for (int b = a; b < 6; b++)
                        {
                            double j_ic_j = (double)math3d::dot3_f4(jac[b], ij[a]);
                            double term = j_ic_j - d2 * u[a] * u[b];

                            // Add second-order Euler curvature term q^T * Sigma^-1 * H_{ab} for rotation block
                            if (a >= 3 && b >= 3)
                            {
                                float[<4>] hab;
                                if (a == 3 && b == 3) { hab = h_xx; }
                                else if (a == 3 && b == 4) { hab = h_xy; }
                                else if (a == 3 && b == 5) { hab = h_xz; }
                                else if (a == 4 && b == 4) { hab = h_yy; }
                                else if (a == 4 && b == 5) { hab = h_yz; }
                                else { hab = h_zz; }
                                term += (double)math3d::dot3_f4(iq, hab);
                            }

                            hess[a * 6 + b] += w * term;
                        }
                    }
                }
            }
        }
    }

    // Symmetrize Hessian
    for (int a = 0; a < 6; a++)
    {
        for (int b = 0; b < a; b++)
        {
            hess[a * 6 + b] = hess[b * 6 + a];
        }
    }

    *out_corr = corr;
    return cost;
}

/// Optimize 6-DoF SE(3) pose on one NDT voxel resolution using damped Newton + Armijo backtracking.
fn NdtResult ndt_optimize_level(
    VoxelGrid* grid,
    Point3* scan,
    int n_pts,
    Pose6 init_pose,
    int max_iters
)
{
    NdtParams params = compute_ndt_params(grid.resolution, 0.55);
    Pose6 pose = init_pose;
    double[6] grad;
    double[36] hess;
    double[6] neg_grad;
    double[6] step;

    int corr = 0;
    double cur_cost = eval_ndt_derivatives(grid, scan, n_pts, pose, params, &grad[0], &hess[0], &corr);
    double lambda = 1.0e-2;
    int iters = 0;

    for (int it = 0; it < max_iters; it++)
    {
        iters = it + 1;
        double g_norm = 0.0;
        for (int k = 0; k < 6; k++)
        {
            neg_grad[k] = -grad[k];
            g_norm += grad[k] * grad[k];
        }
        if (g_norm < 1.0e-8) break;

        // Solve (H + lambda*I) * step = -grad, escalating LM damping until PD descent step is obtained
        bool solved = false;
        double cur_lam = lambda;
        for (int attempt = 0; attempt < 12; attempt++)
        {
            if (math3d::solve_cholesky6(&hess[0], &neg_grad[0], cur_lam, &step[0]))
            {
                double dir_deriv = 0.0;
                for (int k = 0; k < 6; k++) dir_deriv += grad[k] * step[k];
                if (dir_deriv < 0.0)
                {
                    solved = true;
                    break;
                }
            }
            cur_lam *= 8.0;
        }
        if (!solved) break;

        // Clamp step length for numerical stability in far-field basins
        double trans_norm = math3d::sqrt_d(step[0] * step[0] + step[1] * step[1] + step[2] * step[2]);
        double rot_norm = math3d::sqrt_d(step[3] * step[3] + step[4] * step[4] + step[5] * step[5]);
        double max_t = grid.resolution * 0.45;
        double max_r = 0.12;
        double scale = 1.0;
        if (trans_norm > max_t) scale = max_t / trans_norm;
        if (rot_norm * scale > max_r) scale = max_r / rot_norm;
        for (int k = 0; k < 6; k++) step[k] *= scale;

        // Backtracking Armijo line search
        double alpha = 1.0;
        bool accepted = false;
        double best_cost = cur_cost;
        Pose6 best_pose = pose;

        for (int ls = 0; ls < 7; ls++)
        {
            Pose6 cand;
            cand.tx = pose.tx + alpha * step[0];
            cand.ty = pose.ty + alpha * step[1];
            cand.tz = pose.tz + alpha * step[2];
            cand.rx = pose.rx + alpha * step[3];
            cand.ry = pose.ry + alpha * step[4];
            cand.rz = pose.rz + alpha * step[5];

            double c_cost = eval_ndt_cost(grid, scan, n_pts, cand, params);
            if (c_cost < cur_cost - 1.0e-6)
            {
                best_cost = c_cost;
                best_pose = cand;
                accepted = true;
                break;
            }
            alpha *= 0.5;
        }

        if (!accepted)
        {
            lambda *= 4.0;
            if (lambda > 1.0e6) break;
            continue;
        }

        pose = best_pose;
        lambda = (lambda * 0.5 > 1.0e-4) ? (lambda * 0.5) : 1.0e-4;

        double step_mag = alpha * math3d::sqrt_d(
            step[0] * step[0] + step[1] * step[1] + step[2] * step[2] +
            step[3] * step[3] + step[4] * step[4] + step[5] * step[5]
        );
        cur_cost = eval_ndt_derivatives(grid, scan, n_pts, pose, params, &grad[0], &hess[0], &corr);
        if (step_mag < 1.0e-4) break;
    }

    NdtResult res;
    res.pose = pose;
    res.score = -cur_cost;
    res.iterations = iters;
    res.valid_correspondences = corr;
    return res;
}
