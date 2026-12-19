module main;
import math3d;
import body;
import collide;
import constraints;
import solver;
import scene;

// Static linear-memory workspace (zero dynamic heap leaks, 100% reset every call)
BodyWorld g_world;
CollisionSystem g_collide;
ConstraintTable g_constraints;

fn bool self_check()
{
    // 1. Box resting on ground plane must stay supported near y = 0.5 (no tunneling)
    body::world_reset(&g_world);
    collide::collision_reset(&g_collide);
    int b0 = body::world_add_box(
        &g_world, math3d::vec3(0.0f, 0.52f, 0.0f), math3d::quat_identity(),
        math3d::vec3(0.5f, 0.5f, 0.5f), 2.0f, 0.6f, 0.0f
    );
    int b1 = body::world_add_box(
        &g_world, math3d::vec3(0.0f, 1.54f, 0.0f), math3d::quat_identity(),
        math3d::vec3(0.5f, 0.5f, 0.5f), 2.0f, 0.6f, 0.0f
    );

    for (int f = 0; f < 30; f++)
    {
        solver::step_world(&g_world, &g_collide, &g_constraints, 1.0f / 60.0f, 12);
    }

    if (g_world.pos[b0][1] < 0.42f || g_world.pos[b0][1] > 0.60f) return false;
    if (g_world.pos[b1][1] < 1.38f || g_world.pos[b1][1] > 1.65f) return false;

    // 2. Ball-socket joint anchor separation check
    body::world_reset(&g_world);
    collide::collision_reset(&g_collide);
    int anc = body::world_add_box(
        &g_world, math3d::vec3(0.0f, 4.0f, 0.0f), math3d::quat_identity(),
        math3d::vec3(0.25f, 0.25f, 0.25f), 0.0f, 0.5f, 0.0f
    );
    int dyn = body::world_add_box(
        &g_world, math3d::vec3(1.0f, 4.0f, 0.0f), math3d::quat_identity(),
        math3d::vec3(0.4f, 0.2f, 0.2f), 1.5f, 0.5f, 0.0f
    );
    body::world_add_ball_joint(&g_world, anc, dyn, math3d::vec3(0.4f, 4.0f, 0.0f), 1e-4f);

    for (int f = 0; f < 25; f++)
    {
        solver::step_world(&g_world, &g_collide, &g_constraints, 1.0f / 60.0f, 16);
    }
    Vec4 wa = g_world.pos[anc] + math3d::mat3_mul_vec(&g_world.rot[anc], g_world.joints[0].local_anchor_a);
    Vec4 wb = g_world.pos[dyn] + math3d::mat3_mul_vec(&g_world.rot[dyn], g_world.joints[0].local_anchor_b);
    float drift = math3d::vec3_len(wb - wa);
    if (drift > 0.08f) return false;

    return true;
}

fn ulong benchmark() @export("benchmark")
{
    if (!self_check()) return 0xDEAD0001;

    ulong h = 0x504753534F4C5645; // "PGSSOLVE"
    h = scene::run_scene_pyramid(&g_world, &g_collide, &g_constraints, h);
    h = scene::run_scene_joints(&g_world, &g_collide, &g_constraints, h);
    h = scene::run_scene_dominoes(&g_world, &g_collide, &g_constraints, h);
    return h;
}
