module deform;
import math3d;

const int MAX_PARTICLES = 256;
const int MAX_CLUSTERS = 36;
const int MAX_MEMBERS = 64;

struct Cluster
{
    int[MAX_MEMBERS] members;
    int count;
    Vec4 rest_cm;
    Mat3 inv_aqq;
    Vec4 rot_q;
    float total_mass;
    float stiffness;
    float beta_linear;
    float plastic_yield;
    float plastic_creep;
    float plastic_max;
}

struct ColliderSphere
{
    bool active;
    Vec4 center;
    float radius;
}

struct ShapeWorld
{
    int num_particles;
    int num_clusters;
    Vec4[MAX_PARTICLES] pos;
    Vec4[MAX_PARTICLES] rest_pos;
    Vec4[MAX_PARTICLES] vel;
    Vec4[MAX_PARTICLES] goal_sum;
    float[MAX_PARTICLES] weight_sum;
    float[MAX_PARTICLES] mass;
    float[MAX_PARTICLES] inv_mass;
    Vec4[MAX_PARTICLES] plastic_off;

    Cluster[MAX_CLUSTERS] clusters;
    ColliderSphere sphere;
    float floor_y;
    float friction;
    float damping;
    Vec4 gravity;
}

fn void world_reset(ShapeWorld* w)
{
    *w = {};
    w.floor_y = 0.0f;
    w.friction = 0.55f;
    w.damping = 0.35f;
    w.gravity = math3d::vec3(0.0f, -9.81f, 0.0f);
    w.sphere.active = false;
}

fn int add_particle(ShapeWorld* w, Vec4 p, float m)
{
    if (w.num_particles >= MAX_PARTICLES) return -1;
    int id = w.num_particles++;
    w.pos[id] = p;
    w.rest_pos[id] = p;
    w.vel[id] = math3d::vec4_zero();
    w.plastic_off[id] = math3d::vec4_zero();
    w.mass[id] = m > 0.0f ? m : 1.0f;
    w.inv_mass[id] = m > 0.0f ? (1.0f / m) : 0.0f;
    return id;
}

fn void cluster_precompute_rest(ShapeWorld* w, Cluster* cl)
{
    Vec4 cm = math3d::vec4_zero();
    float tot_m = 0.0f;
    for (int k = 0; k < cl.count; k++)
    {
        int pid = cl.members[k];
        float m = w.mass[pid];
        Vec4 rp = w.rest_pos[pid] + w.plastic_off[pid];
        cm += math3d::vec4_scale(rp, m);
        tot_m += m;
    }
    if (tot_m > 1e-8f) cm = math3d::vec4_scale(cm, 1.0f / tot_m);
    cl.rest_cm = cm;
    cl.total_mass = tot_m;

    Mat3 aqq;
    aqq.c0 = math3d::vec4_zero();
    aqq.c1 = math3d::vec4_zero();
    aqq.c2 = math3d::vec4_zero();
    for (int k = 0; k < cl.count; k++)
    {
        int pid = cl.members[k];
        float m = w.mass[pid];
        Vec4 q = (w.rest_pos[pid] + w.plastic_off[pid]) - cm;
        aqq.c0 += math3d::vec4_scale(q, m * q[0]);
        aqq.c1 += math3d::vec4_scale(q, m * q[1]);
        aqq.c2 += math3d::vec4_scale(q, m * q[2]);
    }
    // Tikhonov regularization for coplanar/degenerate stability
    aqq.c0[0] += 1e-5f;
    aqq.c1[1] += 1e-5f;
    aqq.c2[2] += 1e-5f;
    cl.inv_aqq = math3d::mat3_inverse(&aqq);
}

fn int add_cluster(
    ShapeWorld* w,
    int* ids, int count,
    float stiffness, float beta_linear,
    float p_yield, float p_creep, float p_max
)
{
    if (w.num_clusters >= MAX_CLUSTERS || count <= 3 || count > MAX_MEMBERS) return -1;
    int cid = w.num_clusters++;
    Cluster* cl = &w.clusters[cid];
    cl.count = count;
    for (int i = 0; i < count; i++) cl.members[i] = ids[i];
    cl.rot_q = math3d::quat_identity();
    cl.stiffness = stiffness;
    cl.beta_linear = beta_linear;
    cl.plastic_yield = p_yield;
    cl.plastic_creep = p_creep;
    cl.plastic_max = p_max;
    cluster_precompute_rest(w, cl);
    return cid;
}

fn void step_shape_matching(ShapeWorld* w, float dt, int rot_iters)
{
    int np = w.num_particles;
    // 1. External forces & symplectic predict
    for (int i = 0; i < np; i++)
    {
        w.goal_sum[i] = math3d::vec4_zero();
        w.weight_sum[i] = 0.0f;
        if (w.inv_mass[i] <= 0.0f) continue;
        float damp = 1.0f - w.damping * dt;
        if (damp < 0.2f) damp = 0.2f;
        w.vel[i] = math3d::vec4_scale(w.vel[i], damp) + math3d::vec4_scale(w.gravity, dt);
        w.pos[i] += math3d::vec4_scale(w.vel[i], dt);
    }

    // 2. Per-cluster covariance A_pq, polar rotation extraction R, and linear deformation blend
    for (int c = 0; c < w.num_clusters; c++)
    {
        Cluster* cl = &w.clusters[c];
        Vec4 cm = math3d::vec4_zero();
        for (int k = 0; k < cl.count; k++)
        {
            int pid = cl.members[k];
            cm += math3d::vec4_scale(w.pos[pid], w.mass[pid]);
        }
        cm = math3d::vec4_scale(cm, 1.0f / cl.total_mass);

        Mat3 apq;
        apq.c0 = math3d::vec4_zero();
        apq.c1 = math3d::vec4_zero();
        apq.c2 = math3d::vec4_zero();

        for (int k = 0; k < cl.count; k++)
        {
            int pid = cl.members[k];
            float m = w.mass[pid];
            Vec4 p_rel = w.pos[pid] - cm;
            Vec4 q_rel = (w.rest_pos[pid] + w.plastic_off[pid]) - cl.rest_cm;
            apq.c0 += math3d::vec4_scale(p_rel, m * q_rel[0]);
            apq.c1 += math3d::vec4_scale(p_rel, m * q_rel[1]);
            apq.c2 += math3d::vec4_scale(p_rel, m * q_rel[2]);
        }

        math3d::extract_rotation(&apq, &cl.rot_q, rot_iters);
        Mat3 rot = math3d::quat_to_mat3(cl.rot_q);

        Mat3 transform = rot;
        if (cl.beta_linear > 0.0f)
        {
            Mat3 lin = math3d::mat3_mul(&apq, &cl.inv_aqq);
            float det = math3d::mat3_det(&lin);
            if (det > 1e-4f)
            {
                float inv_cbrt = 1.0f / math3d::f32_cbrt(det);
                lin.c0 = math3d::vec4_scale(lin.c0, inv_cbrt);
                lin.c1 = math3d::vec4_scale(lin.c1, inv_cbrt);
                lin.c2 = math3d::vec4_scale(lin.c2, inv_cbrt);
                float b = cl.beta_linear;
                float a = 1.0f - b;
                transform.c0 = math3d::vec4_scale(rot.c0, a) + math3d::vec4_scale(lin.c0, b);
                transform.c1 = math3d::vec4_scale(rot.c1, a) + math3d::vec4_scale(lin.c1, b);
                transform.c2 = math3d::vec4_scale(rot.c2, a) + math3d::vec4_scale(lin.c2, b);
            }
        }

        bool plastic_changed = false;
        for (int k = 0; k < cl.count; k++)
        {
            int pid = cl.members[k];
            Vec4 q_rel = (w.rest_pos[pid] + w.plastic_off[pid]) - cl.rest_cm;
            Vec4 goal = cm + math3d::mat3_mul_vec(&transform, q_rel);
            w.goal_sum[pid] += math3d::vec4_scale(goal, cl.stiffness);
            w.weight_sum[pid] += cl.stiffness;

            // Plastic denting: update rest offset if local frame strain exceeds yield
            if (cl.plastic_creep > 0.0f && w.inv_mass[pid] > 0.0f)
            {
                Vec4 local_cur = math3d::mat3_transpose_mul_vec(&rot, w.pos[pid] - cm);
                Vec4 strain = local_cur - q_rel;
                float s_len = math3d::vec3_len(strain);
                if (s_len > cl.plastic_yield)
                {
                    float excess = s_len - cl.plastic_yield;
                    Vec4 delta_p = math3d::vec4_scale(strain, cl.plastic_creep * (excess / s_len));
                    Vec4 next_p = w.plastic_off[pid] + delta_p;
                    float np_len = math3d::vec3_len(next_p);
                    if (np_len > cl.plastic_max)
                    {
                        next_p = math3d::vec4_scale(next_p, cl.plastic_max / np_len);
                    }
                    w.plastic_off[pid] = next_p;
                    plastic_changed = true;
                }
            }
        }

        if (plastic_changed)
        {
            cluster_precompute_rest(w, cl);
        }
    }

    // 3. Apply shape-matching velocity corrections + floor/sphere collisions
    float inv_dt = 1.0f / dt;
    for (int i = 0; i < np; i++)
    {
        if (w.inv_mass[i] <= 0.0f) continue;
        if (w.weight_sum[i] > 0.0f)
        {
            Vec4 goal = math3d::vec4_scale(w.goal_sum[i], 1.0f / w.weight_sum[i]);
            Vec4 avg_alpha_corr = w.goal_sum[i] - math3d::vec4_scale(w.pos[i], w.weight_sum[i]);
            float w_eff = w.weight_sum[i] > 1.0f ? w.weight_sum[i] : 1.0f;
            Vec4 delta = math3d::vec4_scale(avg_alpha_corr, 1.0f / w_eff);
            // Goal blend
            if (w.weight_sum[i] >= 1.0f)
            {
                delta = goal - w.pos[i];
                // scale by capped cluster stiffness average
                float avg_k = w.weight_sum[i] / 4.0f;
                if (avg_k > 1.0f) avg_k = 1.0f;
                if (avg_k < 0.75f) avg_k = 0.75f;
                delta = math3d::vec4_scale(delta, avg_k);
            }
            w.vel[i] += math3d::vec4_scale(delta, inv_dt);
            w.pos[i] += delta;
        }

        // Floor plane contact + friction
        if (w.pos[i][1] < w.floor_y)
        {
            w.pos[i][1] = w.floor_y;
            if (w.vel[i][1] < 0.0f) w.vel[i][1] = -0.15f * w.vel[i][1];
            w.vel[i][0] *= (1.0f - w.friction);
            w.vel[i][2] *= (1.0f - w.friction);
        }

        // Rigid spherical indenter
        if (w.sphere.active)
        {
            Vec4 d = w.pos[i] - w.sphere.center;
            float r2 = math3d::vec3_len_sq(d);
            float rad = w.sphere.radius;
            if (r2 < rad * rad && r2 > 1e-10f)
            {
                float r = math3d::f32_sqrt(r2);
                Vec4 n = math3d::vec4_scale(d, 1.0f / r);
                w.pos[i] = w.sphere.center + math3d::vec4_scale(n, rad);
                float vn = math3d::vec3_dot(w.vel[i], n);
                if (vn < 0.0f)
                {
                    w.vel[i] -= math3d::vec4_scale(n, vn * 1.1f);
                }
            }
        }
    }
}

fn ulong hash_world(ShapeWorld* w, ulong seed)
{
    ulong h = seed;
    for (int i = 0; i < w.num_particles; i++)
    {
        int qx = (int)(w.pos[i][0] * 8192.0f);
        int qy = (int)(w.pos[i][1] * 8192.0f);
        int qz = (int)(w.pos[i][2] * 8192.0f);
        ulong m = ((ulong)(uint)qx << 40) ^ ((ulong)(uint)qy << 20) ^ (ulong)(uint)qz;
        h ^= m;
        h *= 1099511628211UL;
    }
    return h;
}
