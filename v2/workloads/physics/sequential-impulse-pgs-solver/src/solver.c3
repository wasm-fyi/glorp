module solver;
import math3d;
import body;
import collide;
import constraints;

struct SolverStats
{
    float initial_residual;
    float final_residual;
    float total_impulse;
}

// Multi-value-friendly return struct for solver iteration metrics
fn SolverStats pgs_solve(
    ConstraintTable* ct,
    BodyWorld* w,
    CollisionSystem* cs,
    int iterations
)
{
    int nrows = ct.count;

    // 1. Warm-start pass: inject cached impulses directly into body velocities
    for (int r = 0; r < nrows; r++)
    {
        float lam = ct.lambda[r];
        if (lam == 0.0f) continue;

        int a = ct.body_a[r];
        int b = ct.body_b[r];
        if (a >= 0)
        {
            w.lin_vel[a] = w.lin_vel[a] + math3d::vec4_scale(ct.m_va[r], lam);
            w.ang_vel[a] = w.ang_vel[a] + math3d::vec4_scale(ct.m_wa[r], lam);
        }
        if (b >= 0)
        {
            w.lin_vel[b] = w.lin_vel[b] + math3d::vec4_scale(ct.m_vb[r], lam);
            w.ang_vel[b] = w.ang_vel[b] + math3d::vec4_scale(ct.m_wb[r], lam);
        }
    }

    SolverStats stats;
    stats.initial_residual = 0.0f;
    stats.final_residual = 0.0f;
    stats.total_impulse = 0.0f;

    // 2. Projected Gauss-Seidel (PGS) Sequential Impulse iterations
    for (int iter = 0; iter < iterations; iter++)
    {
        float res_acc = 0.0f;
        for (int r = 0; r < nrows; r++)
        {
            float inv_m = ct.inv_eff_mass[r];
            if (inv_m == 0.0f) continue;

            int a = ct.body_a[r];
            int b = ct.body_b[r];

            // Compute J * v using SIMD float[<4>] vector products
            float jv = 0.0f;
            if (a >= 0)
            {
                jv += math3d::vec3_dot(ct.j_va[r], w.lin_vel[a])
                    + math3d::vec3_dot(ct.j_wa[r], w.ang_vel[a]);
            }
            if (b >= 0)
            {
                jv += math3d::vec3_dot(ct.j_vb[r], w.lin_vel[b])
                    + math3d::vec3_dot(ct.j_wb[r], w.ang_vel[b]);
            }

            float old_lam = ct.lambda[r];
            float delta = (ct.rhs[r] - jv - ct.cfm[r] * old_lam) * inv_m;

            // Update dynamic Coulomb friction cone bounds from coupled normal impulse
            float lo = ct.lo[r];
            float hi = ct.hi[r];
            int nr = ct.normal_row[r];
            if (nr >= 0)
            {
                float max_f = ct.mu[r] * ct.lambda[nr];
                lo = -max_f;
                hi =  max_f;
            }

            float new_lam = math3d::f32_clamp(old_lam + delta, lo, hi);
            float applied = new_lam - old_lam;
            ct.lambda[r] = new_lam;

            res_acc += math3d::f32_abs(applied);

            if (applied != 0.0f)
            {
                if (a >= 0)
                {
                    w.lin_vel[a] = w.lin_vel[a] + math3d::vec4_scale(ct.m_va[r], applied);
                    w.ang_vel[a] = w.ang_vel[a] + math3d::vec4_scale(ct.m_wa[r], applied);
                }
                if (b >= 0)
                {
                    w.lin_vel[b] = w.lin_vel[b] + math3d::vec4_scale(ct.m_vb[r], applied);
                    w.ang_vel[b] = w.ang_vel[b] + math3d::vec4_scale(ct.m_wb[r], applied);
                }
            }
        }

        if (iter == 0) stats.initial_residual = res_acc;
        if (iter == iterations - 1) stats.final_residual = res_acc;
    }

    // 3. Write converged impulses back to persistent warm-start cache & joints
    float imp_sum = 0.0f;
    for (int r = 0; r < nrows; r++)
    {
        float lam = ct.lambda[r];
        imp_sum += math3d::f32_abs(lam);
        int slot = ct.cache_slot[r];
        int comp = ct.cache_comp[r];

        if (ct.kind[r] == constraints::ROW_JOINT)
        {
            Joint* jt = &w.joints[slot];
            if (comp == 0) { jt.warm_lambda0 = lam; }
            else if (comp == 1) { jt.warm_lambda1 = lam; }
            else if (comp == 2) { jt.warm_lambda2 = lam; }
            else if (comp == 3) { jt.warm_lambda3 = lam; }
            else if (comp == 4) { jt.warm_lambda4 = lam; }
        }
        else
        {
            if (comp == 0) { cs.cache[slot].lambda_n = lam; }
            else if (comp == 1) { cs.cache[slot].lambda_t1 = lam; }
            else if (comp == 2) { cs.cache[slot].lambda_t2 = lam; }
        }
    }
    stats.total_impulse = imp_sum;
    return stats;
}

fn SolverStats step_world(
    BodyWorld* w,
    CollisionSystem* cs,
    ConstraintTable* ct,
    float dt,
    int pg_iters
)
{
    body::world_integrate_forces(w, dt);
    collide::collision_detect_all(cs, w);
    constraints::build_all_constraints(ct, w, cs, dt);
    SolverStats stats = pgs_solve(ct, w, cs, pg_iters);
    body::world_integrate_positions(w, dt);
    return stats;
}
