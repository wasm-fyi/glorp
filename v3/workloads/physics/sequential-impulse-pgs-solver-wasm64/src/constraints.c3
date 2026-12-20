module constraints;
import math3d;
import body;
import collide;

const int MAX_ROWS = 2048;

const int ROW_CONTACT_NORMAL   = 0;
const int ROW_CONTACT_FRICTION = 1;
const int ROW_JOINT            = 2;

// SoA (Structure-of-Arrays) Jacobian Constraint Rows packed in SIMD float[<4>]
struct ConstraintTable
{
    int count;

    // SIMD-packed Jacobians: J_vA, J_wA, J_vB, J_wB
    Vec4[MAX_ROWS] j_va;
    Vec4[MAX_ROWS] j_wa;
    Vec4[MAX_ROWS] j_vb;
    Vec4[MAX_ROWS] j_wb;

    // Pre-multiplied inverse-mass Jacobians: M^-1 * J^T
    Vec4[MAX_ROWS] m_va;
    Vec4[MAX_ROWS] m_wa;
    Vec4[MAX_ROWS] m_vb;
    Vec4[MAX_ROWS] m_wb;

    float[MAX_ROWS] inv_eff_mass;
    float[MAX_ROWS] rhs;
    float[MAX_ROWS] lambda;
    float[MAX_ROWS] lo;
    float[MAX_ROWS] hi;
    float[MAX_ROWS] mu;          // Friction coefficient for friction rows
    float[MAX_ROWS] cfm;         // Softness diagonal regularization

    int[MAX_ROWS] body_a;
    int[MAX_ROWS] body_b;
    int[MAX_ROWS] kind;
    int[MAX_ROWS] normal_row;    // Index of coupled normal row for Coulomb cone
    int[MAX_ROWS] cache_slot;    // Warm-start cache slot or joint index
    int[MAX_ROWS] cache_comp;    // Component index (0=n,1=t1,2=t2 or joint row 0..4)
}

fn int push_row(
    ConstraintTable* ct,
    BodyWorld* w,
    int a,
    int b,
    Vec4 j_va,
    Vec4 j_wa,
    Vec4 j_vb,
    Vec4 j_wb,
    float rhs,
    float lo,
    float hi,
    float cfm,
    float warm_lambda,
    int kind,
    int normal_row,
    float mu,
    int cache_slot,
    int cache_comp
)
{
    if (ct.count >= MAX_ROWS) return -1;
    int r = ct.count++;

    ct.body_a[r] = a;
    ct.body_b[r] = b;
    ct.j_va[r] = j_va;
    ct.j_wa[r] = j_wa;
    ct.j_vb[r] = j_vb;
    ct.j_wb[r] = j_wb;

    Vec4 m_va = math3d::vec4_zero();
    Vec4 m_wa = math3d::vec4_zero();
    Vec4 m_vb = math3d::vec4_zero();
    Vec4 m_wb = math3d::vec4_zero();

    float eff = cfm;
    if (a >= 0 && w.inv_mass[a] > 0.0f)
    {
        m_va = math3d::vec4_scale(j_va, w.inv_mass[a]);
        m_wa = math3d::mat3_mul_vec(&w.world_inv_inertia[a], j_wa);
        eff += math3d::vec3_dot(j_va, m_va) + math3d::vec3_dot(j_wa, m_wa);
    }
    if (b >= 0 && w.inv_mass[b] > 0.0f)
    {
        m_vb = math3d::vec4_scale(j_vb, w.inv_mass[b]);
        m_wb = math3d::mat3_mul_vec(&w.world_inv_inertia[b], j_wb);
        eff += math3d::vec3_dot(j_vb, m_vb) + math3d::vec3_dot(j_wb, m_wb);
    }

    ct.m_va[r] = m_va;
    ct.m_wa[r] = m_wa;
    ct.m_vb[r] = m_vb;
    ct.m_wb[r] = m_wb;
    ct.inv_eff_mass[r] = eff > 1e-9f ? (1.0f / eff) : 0.0f;
    ct.rhs[r] = rhs;
    ct.lambda[r] = warm_lambda;
    ct.lo[r] = lo;
    ct.hi[r] = hi;
    ct.cfm[r] = cfm;
    ct.kind[r] = kind;
    ct.normal_row[r] = normal_row;
    ct.mu[r] = mu;
    ct.cache_slot[r] = cache_slot;
    ct.cache_comp[r] = cache_comp;
    return r;
}

fn void build_all_constraints(ConstraintTable* ct, BodyWorld* w, CollisionSystem* cs, float dt)
{
    ct.count = 0;
    float inv_dt = 1.0f / dt;
    const float BAUMGARTE_CONTACT = 0.22f;
    const float SLOP = 0.004f;
    const float WARM_FACTOR = 0.85f;

    // 1. Contact Constraints (1 normal + 2 Coulomb tangent friction rows per contact)
    for (int i = 0; i < cs.contact_count; i++)
    {
        ContactPoint* cp = &cs.contacts[i];
        int a = cp.body_a;
        int b = cp.body_b;
        Vec4 n = cp.normal;

        Vec4 ra = a >= 0 ? (cp.pos - w.pos[a]) : math3d::vec4_zero();
        Vec4 rb = b >= 0 ? (cp.pos - w.pos[b]) : math3d::vec4_zero();

        // Relative velocity at contact point
        Vec4 va = a >= 0 ? (w.lin_vel[a] + math3d::vec3_cross(w.ang_vel[a], ra)) : math3d::vec4_zero();
        Vec4 vb = b >= 0 ? (w.lin_vel[b] + math3d::vec3_cross(w.ang_vel[b], rb)) : math3d::vec4_zero();
        float vn = math3d::vec3_dot(vb - va, n);

        float mu_a = a >= 0 ? w.friction[a] : 0.65f;
        float mu_b = b >= 0 ? w.friction[b] : 0.65f;
        float mu = math3d::f32_sqrt(mu_a * mu_b);

        float rest_a = a >= 0 ? w.restitution[a] : 0.1f;
        float rest_b = b >= 0 ? w.restitution[b] : 0.1f;
        float rest = math3d::f32_max(rest_a, rest_b);

        // Restitution velocity bias (only for impacts exceeding threshold)
        float bounce_bias = vn < -1.2f ? (-rest * vn) : 0.0f;
        float pen_err = math3d::f32_max(cp.depth - SLOP, 0.0f);
        float baumgarte = BAUMGARTE_CONTACT * inv_dt * pen_err;
        float rhs_n = math3d::f32_max(baumgarte, bounce_bias);

        WarmEntry* we = &cs.cache[cp.cache_slot];
        float warm_n  = math3d::f32_max(we.lambda_n * WARM_FACTOR, 0.0f);
        float warm_t1 = we.lambda_t1 * WARM_FACTOR;
        float warm_t2 = we.lambda_t2 * WARM_FACTOR;

        Vec4 j_wa = a >= 0 ? -math3d::vec3_cross(ra, n) : math3d::vec4_zero();
        Vec4 j_wb = b >= 0 ?  math3d::vec3_cross(rb, n) : math3d::vec4_zero();

        int n_row = push_row(
            ct, w, a, b,
            a >= 0 ? -n : math3d::vec4_zero(), j_wa,
            b >= 0 ?  n : math3d::vec4_zero(), j_wb,
            rhs_n, 0.0f, 1e20f, 1e-5f, warm_n,
            ROW_CONTACT_NORMAL, -1, mu, cp.cache_slot, 0
        );
        if (n_row < 0) break;

        // Orthonormal tangent basis (t1, t2)
        Vec4 t1;
        Vec4 t2;
        math3d::build_tangent_basis(n, &t1, &t2);

        float max_f = mu * warm_n;
        warm_t1 = math3d::f32_clamp(warm_t1, -max_f, max_f);
        warm_t2 = math3d::f32_clamp(warm_t2, -max_f, max_f);

        push_row(
            ct, w, a, b,
            a >= 0 ? -t1 : math3d::vec4_zero(), a >= 0 ? -math3d::vec3_cross(ra, t1) : math3d::vec4_zero(),
            b >= 0 ?  t1 : math3d::vec4_zero(), b >= 0 ?  math3d::vec3_cross(rb, t1) : math3d::vec4_zero(),
            0.0f, -max_f, max_f, 1e-5f, warm_t1,
            ROW_CONTACT_FRICTION, n_row, mu, cp.cache_slot, 1
        );

        push_row(
            ct, w, a, b,
            a >= 0 ? -t2 : math3d::vec4_zero(), a >= 0 ? -math3d::vec3_cross(ra, t2) : math3d::vec4_zero(),
            b >= 0 ?  t2 : math3d::vec4_zero(), b >= 0 ?  math3d::vec3_cross(rb, t2) : math3d::vec4_zero(),
            0.0f, -max_f, max_f, 1e-5f, warm_t2,
            ROW_CONTACT_FRICTION, n_row, mu, cp.cache_slot, 2
        );
    }

    // 2. Bilateral Joint Constraints (Ball-Socket, Hinge, Distance)
    const float BAUMGARTE_JOINT = 0.30f;
    for (int j = 0; j < w.joint_count; j++)
    {
        Joint* jt = &w.joints[j];
        int a = jt.body_a;
        int b = jt.body_b;

        Vec4 ra = math3d::mat3_mul_vec(&w.rot[a], jt.local_anchor_a);
        Vec4 rb = math3d::mat3_mul_vec(&w.rot[b], jt.local_anchor_b);
        Vec4 wa = w.pos[a] + ra;
        Vec4 wb = w.pos[b] + rb;
        Vec4 err = wb - wa;

        if (jt.type == body::JOINT_BALL_SOCKET || jt.type == body::JOINT_HINGE)
        {
            Vec4[3] axes = {
                math3d::vec3(1.0f, 0.0f, 0.0f),
                math3d::vec3(0.0f, 1.0f, 0.0f),
                math3d::vec3(0.0f, 0.0f, 1.0f)
            };
            float[3] warm = {
                jt.warm_lambda0 * WARM_FACTOR,
                jt.warm_lambda1 * WARM_FACTOR,
                jt.warm_lambda2 * WARM_FACTOR
            };

            for (int k = 0; k < 3; k++)
            {
                Vec4 ax = axes[k];
                float c_err = math3d::vec3_dot(err, ax);
                float rhs = -BAUMGARTE_JOINT * inv_dt * c_err;
                push_row(
                    ct, w, a, b,
                    -ax, -math3d::vec3_cross(ra, ax),
                     ax,  math3d::vec3_cross(rb, ax),
                    rhs, -1e20f, 1e20f, jt.compliance, warm[k],
                    ROW_JOINT, -1, 0.0f, j, k
                );
            }

            if (jt.type == body::JOINT_HINGE)
            {
                // 2 angular alignment rows forcing axis_b perpendicular to (u1, u2) orthogonal to axis_a
                Vec4 ha = math3d::vec3_norm(math3d::mat3_mul_vec(&w.rot[a], jt.local_axis_a));
                Vec4 hb = math3d::vec3_norm(math3d::mat3_mul_vec(&w.rot[b], jt.local_axis_b));
                Vec4 u1;
                Vec4 u2;
                math3d::build_tangent_basis(ha, &u1, &u2);

                Vec4 ang_axis1 = math3d::vec3_cross(hb, u1);
                Vec4 ang_axis2 = math3d::vec3_cross(hb, u2);
                float c1 = math3d::vec3_dot(hb, u1);
                float c2 = math3d::vec3_dot(hb, u2);

                push_row(
                    ct, w, a, b,
                    math3d::vec4_zero(), -ang_axis1,
                    math3d::vec4_zero(),  ang_axis1,
                    -BAUMGARTE_JOINT * inv_dt * c1, -1e20f, 1e20f, jt.compliance + 1e-4f,
                    jt.warm_lambda3 * WARM_FACTOR,
                    ROW_JOINT, -1, 0.0f, j, 3
                );
                push_row(
                    ct, w, a, b,
                    math3d::vec4_zero(), -ang_axis2,
                    math3d::vec4_zero(),  ang_axis2,
                    -BAUMGARTE_JOINT * inv_dt * c2, -1e20f, 1e20f, jt.compliance + 1e-4f,
                    jt.warm_lambda4 * WARM_FACTOR,
                    ROW_JOINT, -1, 0.0f, j, 4
                );
            }
        }
        else if (jt.type == body::JOINT_DISTANCE)
        {
            float dist = math3d::vec3_len(err);
            Vec4 dir = dist > 1e-6f ? math3d::vec4_scale(err, 1.0f / dist) : math3d::vec3(0.0f, 1.0f, 0.0f);
            float c_err = dist - jt.target_dist;
            float rhs = -BAUMGARTE_JOINT * inv_dt * c_err;
            push_row(
                ct, w, a, b,
                -dir, -math3d::vec3_cross(ra, dir),
                 dir,  math3d::vec3_cross(rb, dir),
                rhs, -1e20f, 1e20f, jt.compliance, jt.warm_lambda0 * WARM_FACTOR,
                ROW_JOINT, -1, 0.0f, j, 0
            );
        }
    }
}
