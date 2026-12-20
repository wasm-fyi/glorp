module scenes;
import math3d;
import deform;

fn bool verify_polar_decomposition()
{
    Vec4 axis = math3d::vec3(0.4f, 0.7f, -0.5f);
    Vec4 q_true = math3d::quat_from_axis_angle(axis, 0.95f);
    Mat3 r_true = math3d::quat_to_mat3(q_true);

    // Construct deformed matrix A = R_true * S with symmetric positive-definite S
    Mat3 sym;
    sym.c0 = math3d::vec3(1.45f, 0.12f, -0.05f);
    sym.c1 = math3d::vec3(0.12f, 0.72f, 0.08f);
    sym.c2 = math3d::vec3(-0.05f, 0.08f, 1.10f);
    Mat3 a = math3d::mat3_mul(&r_true, &sym);

    Vec4 q_est = math3d::quat_identity();
    math3d::extract_rotation(&a, &q_est, 16);
    Mat3 r_est = math3d::quat_to_mat3(q_est);

    Vec4 e0 = r_est.c0 - r_true.c0;
    Vec4 e1 = r_est.c1 - r_true.c1;
    Vec4 e2 = r_est.c2 - r_true.c2;
    float err = math3d::vec3_len_sq(e0) + math3d::vec3_len_sq(e1) + math3d::vec3_len_sq(e2);
    return err < 1.0e-4f;
}

// Scene 1: Elastic 4x4x4 jelly cube bouncing on floor with volume-conserving linear+polar match.
fn ulong run_scene_jelly_bounce(ShapeWorld* w, ulong h)
{
    deform::world_reset(w);
    int[64] ids;
    int cnt = 0;
    for (int ix = 0; ix < 4; ix++)
    {
        for (int iy = 0; iy < 4; iy++)
        {
            for (int iz = 0; iz < 4; iz++)
            {
                int id = deform::add_particle(
                    w,
                    math3d::vec3(((float)ix - 1.5f) * 0.24f, 0.85f + (float)iy * 0.24f, ((float)iz - 1.5f) * 0.24f),
                    0.12f
                );
                w.vel[id] = math3d::vec3(0.8f, -2.5f, 0.3f);
                ids[cnt++] = id;
            }
        }
    }
    deform::add_cluster(w, &ids[0], cnt, 0.72f, 0.40f, 10.0f, 0.0f, 0.0f);

    for (int step = 0; step < 160; step++)
    {
        deform::step_shape_matching(w, 1.0f / 120.0f, 6);
    }

    float avg_y = 0.0f;
    for (int i = 0; i < w.num_particles; i++) avg_y += w.pos[i][1];
    avg_y /= (float)w.num_particles;
    if (avg_y < 0.15f || avg_y > 0.90f) return 0xDEAD1001UL;

    return deform::hash_world(w, h);
}

// Scene 2: Plastically dentable 5x3x5 multi-cluster soft block struck by heavy sphere indenter.
fn ulong run_scene_plastic_dent(ShapeWorld* w, ulong h)
{
    deform::world_reset(w);
    const int NX = 5;
    const int NY = 3;
    const int NZ = 5;
    for (int ix = 0; ix < NX; ix++)
    {
        for (int iy = 0; iy < NY; iy++)
        {
            for (int iz = 0; iz < NZ; iz++)
            {
                float m = (iy == 0) ? 0.0f : 0.10f; // Pin bottom base
                deform::add_particle(
                    w,
                    math3d::vec3(((float)ix - 2.0f) * 0.22f, 0.02f + (float)iy * 0.22f, ((float)iz - 2.0f) * 0.22f),
                    m
                );
            }
        }
    }

    // Create overlapping 3x3x3 shape-matching clusters across X and Z
    int[27] cids;
    for (int cx = 0; cx <= NX - 3; cx++)
    {
        for (int cz = 0; cz <= NZ - 3; cz++)
        {
            int k = 0;
            for (int dx = 0; dx < 3; dx++)
            {
                for (int dy = 0; dy < NY; dy++)
                {
                    for (int dz = 0; dz < 3; dz++)
                    {
                        cids[k++] = ((cx + dx) * NY + dy) * NZ + (cz + dz);
                    }
                }
            }
            deform::add_cluster(w, &cids[0], k, 0.65f, 0.25f, 0.035f, 0.40f, 0.22f);
        }
    }

    w.sphere.active = true;
    w.sphere.radius = 0.28f;
    w.sphere.center = math3d::vec3(0.0f, 0.85f, 0.0f);

    for (int step = 0; step < 160; step++)
    {
        if (step < 80)
        {
            w.sphere.center[1] = 0.85f - (float)step * (0.42f / 80.0f);
        }
        else
        {
            w.sphere.center[1] = 0.43f + (float)(step - 80) * (0.55f / 80.0f);
        }
        deform::step_shape_matching(w, 1.0f / 120.0f, 5);
    }

    // Verify permanent plastic dent remains at top-center particle (2, 2, 2)
    int center_top = (2 * NY + 2) * NZ + 2;
    if (w.pos[center_top][1] > 0.43f) return 0xDEAD2001UL;

    return deform::hash_world(w, h);
}

// Scene 3: Cantilevered 9x3x3 multi-cluster jelly beam bending smoothly under gravity.
fn ulong run_scene_jelly_beam(ShapeWorld* w, ulong h)
{
    deform::world_reset(w);
    const int NX = 9;
    const int NY = 3;
    const int NZ = 3;
    for (int ix = 0; ix < NX; ix++)
    {
        for (int iy = 0; iy < NY; iy++)
        {
            for (int iz = 0; iz < NZ; iz++)
            {
                float m = (ix == 0) ? 0.0f : 0.09f;
                deform::add_particle(
                    w,
                    math3d::vec3((float)ix * 0.22f, 1.4f + (float)iy * 0.22f, ((float)iz - 1.0f) * 0.22f),
                    m
                );
            }
        }
    }

    int[27] cids;
    for (int cx = 0; cx <= NX - 3; cx++)
    {
        int k = 0;
        for (int dx = 0; dx < 3; dx++)
        {
            for (int dy = 0; dy < NY; dy++)
            {
                for (int dz = 0; dz < NZ; dz++)
                {
                    cids[k++] = ((cx + dx) * NY + dy) * NZ + dz;
                }
            }
        }
        deform::add_cluster(w, &cids[0], k, 0.78f, 0.30f, 10.0f, 0.0f, 0.0f);
    }

    for (int step = 0; step < 150; step++)
    {
        deform::step_shape_matching(w, 1.0f / 120.0f, 5);
    }

    return deform::hash_world(w, h);
}
