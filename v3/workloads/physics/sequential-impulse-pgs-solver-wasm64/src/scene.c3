module scene;
import math3d;
import body;
import collide;
import constraints;
import solver;

fn ulong hash_world_state(BodyWorld* w, SolverStats* st, ulong h)
{
    for (int i = 0; i < w.count; i++)
    {
        for (int k = 0; k < 3; k++)
        {
            h = math3d::mix64(h ^ (ulong)math3d::canonical_f32_bits(w.pos[i][k]));
            h = math3d::mix64(h ^ (ulong)math3d::canonical_f32_bits(w.lin_vel[i][k]));
            h = math3d::mix64(h ^ (ulong)math3d::canonical_f32_bits(w.ang_vel[i][k]));
        }
        for (int k = 0; k < 4; k++)
        {
            h = math3d::mix64(h ^ (ulong)math3d::canonical_f32_bits(w.quat[i][k]));
        }
    }
    h = math3d::mix64(h ^ (ulong)math3d::canonical_f32_bits(st.total_impulse));
    h = math3d::mix64(h ^ (ulong)math3d::canonical_f32_bits(st.final_residual));
    return h;
}

// Scene 1: 3D Box Pyramid + Heavy Top Cap (tests multi-point SAT, warm-starting, Coulomb friction)
fn ulong run_scene_pyramid(BodyWorld* w, CollisionSystem* cs, ConstraintTable* ct, ulong h)
{
    body::world_reset(w);
    collide::collision_reset(cs);

    Vec4 he = math3d::vec3(0.45f, 0.45f, 0.45f);
    Vec4 q0 = math3d::quat_identity();

    // 4x4 -> 3x3 -> 2x2 -> 1x1 3D stepped pyramid (30 dynamic rigid boxes)
    int layers = 4;
    for (int ly = 0; ly < layers; ly++)
    {
        int dim = layers - ly;
        float y = 0.45f + (float)ly * 0.905f;
        float offset = -0.5f * (float)(dim - 1) * 0.96f;
        float mass = (ly == layers - 1) ? 4.0f : 1.2f;
        for (int ix = 0; ix < dim; ix++)
        {
            for (int iz = 0; iz < dim; iz++)
            {
                float x = offset + (float)ix * 0.96f;
                float z = offset + (float)iz * 0.96f;
                // Slight deterministic twist on alternating boxes for rich SAT clipping
                float yaw = (((ix + iz + ly) & 1) == 0) ? 0.04f : -0.04f;
                Vec4 q = math3d::quat_from_axis_angle(math3d::vec3(0.0f, 1.0f, 0.0f), yaw);
                body::world_add_box(w, math3d::vec3(x, y, z), q, he, mass, 0.65f, 0.05f);
            }
        }
    }

    // Add a side-impact projectile cube hitting the pyramid at t=0
    int proj = body::world_add_box(
        w,
        math3d::vec3(-4.2f, 1.9f, 0.15f),
        math3d::quat_from_axis_angle(math3d::vec3(0.2f, 1.0f, 0.3f), 0.5f),
        math3d::vec3(0.55f, 0.55f, 0.55f),
        6.0f, 0.5f, 0.25f
    );
    w.lin_vel[proj] = math3d::vec3(8.5f, 0.8f, -0.4f);
    w.ang_vel[proj] = math3d::vec3(1.2f, -2.5f, 0.7f);

    SolverStats last;
    float dt = 1.0f / 60.0f;
    for (int f = 0; f < 65; f++)
    {
        last = solver::step_world(w, cs, ct, dt, 14);
        if ((f & 15) == 15)
        {
            h = math3d::mix64(h ^ (ulong)cs.contact_count ^ ((ulong)ct.count << 16));
        }
    }
    return hash_world_state(w, &last, h);
}

// Scene 2: Articulated Hinge & Ball-Socket Pendulum Chain smashing into a Box Stack
fn ulong run_scene_joints(BodyWorld* w, CollisionSystem* cs, ConstraintTable* ct, ulong h)
{
    body::world_reset(w);
    collide::collision_reset(cs);

    Vec4 q0 = math3d::quat_identity();
    // Static ceiling anchor
    int anchor = body::world_add_box(
        w, math3d::vec3(0.0f, 7.0f, 0.0f), q0,
        math3d::vec3(0.4f, 0.25f, 0.4f), 0.0f, 0.5f, 0.1f
    );

    // 5-link pendulum chain connected by alternating Hinge & Ball-Socket joints
    int prev = anchor;
    for (int i = 0; i < 5; i++)
    {
        float x = (float)(i + 1) * 1.15f;
        float y = 7.0f - (float)(i + 1) * 0.2f;
        float m = (i == 4) ? 8.0f : 1.5f;
        Vec4 he = (i == 4) ? math3d::vec3(0.55f, 0.55f, 0.55f) : math3d::vec3(0.5f, 0.18f, 0.18f);
        int link = body::world_add_box(w, math3d::vec3(x, y, 0.0f), q0, he, m, 0.5f, 0.2f);
        Vec4 jpos = math3d::vec3(x - 0.55f, y + 0.1f, 0.0f);
        if ((i & 1) == 0)
        {
            body::world_add_hinge_joint(w, prev, link, jpos, math3d::vec3(0.0f, 0.0f, 1.0f), 1e-4f);
        }
        else
        {
            body::world_add_ball_joint(w, prev, link, jpos, 1e-4f);
        }
        prev = link;
    }

    // Second parallel chain with distance rod constraint
    int anchor2 = body::world_add_box(
        w, math3d::vec3(-2.5f, 6.2f, 1.2f), q0,
        math3d::vec3(0.3f, 0.2f, 0.3f), 0.0f, 0.5f, 0.1f
    );
    int bob2 = body::world_add_box(
        w, math3d::vec3(-4.2f, 4.8f, 1.2f), q0,
        math3d::vec3(0.45f, 0.45f, 0.45f), 4.0f, 0.5f, 0.3f
    );
    body::world_add_distance_joint(
        w, anchor2, bob2,
        math3d::vec3(-2.5f, 6.0f, 1.2f),
        math3d::vec3(-4.2f, 5.2f, 1.2f),
        1e-4f
    );

    // Target box wall waiting below pendulum arc
    for (int col = 0; col < 3; col++)
    {
        for (int row = 0; row < 4; row++)
        {
            float bx = -1.8f + (float)col * 0.92f;
            float by = 0.42f + (float)row * 0.85f;
            body::world_add_box(
                w, math3d::vec3(bx, by, 0.0f), q0,
                math3d::vec3(0.42f, 0.42f, 0.42f), 1.0f, 0.6f, 0.1f
            );
        }
    }

    SolverStats last;
    float dt = 1.0f / 60.0f;
    for (int f = 0; f < 70; f++)
    {
        last = solver::step_world(w, cs, ct, dt, 14);
        if ((f & 15) == 15)
        {
            h = math3d::mix64(h ^ (ulong)cs.contact_count ^ ((ulong)ct.count << 16));
        }
    }
    return hash_world_state(w, &last, h);
}

// Scene 3: Angled Tumbling Domino & Arch Collapse
fn ulong run_scene_dominoes(BodyWorld* w, CollisionSystem* cs, ConstraintTable* ct, ulong h)
{
    body::world_reset(w);
    collide::collision_reset(cs);

    Vec4 q0 = math3d::quat_identity();
    // 14 tall domino slabs along a curve
    for (int i = 0; i < 14; i++)
    {
        float x = -4.5f + (float)i * 0.72f;
        float z = 0.25f * math3d::f32_sin((float)i * 0.35f);
        float yaw = 0.12f * math3d::f32_cos((float)i * 0.35f);
        Vec4 q = math3d::quat_from_axis_angle(math3d::vec3(0.0f, 1.0f, 0.0f), yaw);
        int id = body::world_add_box(
            w, math3d::vec3(x, 0.95f, z), q,
            math3d::vec3(0.14f, 0.95f, 0.48f), 1.4f, 0.55f, 0.15f
        );
        if (i == 0)
        {
            // Tip first domino forward
            w.lin_vel[id] = math3d::vec3(3.4f, 0.0f, 0.0f);
            w.ang_vel[id] = math3d::vec3(0.0f, 0.0f, -4.5f);
        }
    }

    // Add a static ramp + 6 tumbling cubes rolling down
    int ramp = body::world_add_box(
        w, math3d::vec3(6.5f, 1.1f, 0.0f),
        math3d::quat_from_axis_angle(math3d::vec3(0.0f, 0.0f, 1.0f), 0.32f),
        math3d::vec3(2.4f, 0.18f, 1.6f), 0.0f, 0.35f, 0.1f
    );
    (void)ramp;

    for (int i = 0; i < 6; i++)
    {
        float rx = 5.4f + (float)(i % 3) * 0.95f;
        float rz = -0.6f + (float)(i / 3) * 1.1f;
        Vec4 q = math3d::quat_from_axis_angle(math3d::vec3(1.0f, 0.5f, 0.2f), 0.25f * (float)i);
        body::world_add_box(
            w, math3d::vec3(rx, 2.8f + (float)i * 0.35f, rz), q,
            math3d::vec3(0.32f, 0.32f, 0.32f), 1.8f, 0.4f, 0.25f
        );
    }

    SolverStats last;
    float dt = 1.0f / 60.0f;
    for (int f = 0; f < 65; f++)
    {
        last = solver::step_world(w, cs, ct, dt, 14);
        if ((f & 15) == 15)
        {
            h = math3d::mix64(h ^ (ulong)cs.contact_count ^ ((ulong)ct.count << 16));
        }
    }
    return hash_world_state(w, &last, h);
}
