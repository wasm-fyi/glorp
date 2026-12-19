module scene;
import math3d;

const int MAX_TRIS = 2048;

struct Triangle
{
    Vec4 v0;
    Vec4 v1;
    Vec4 v2;
    Vec4 centroid;
    Aabb bounds;
}

struct SceneData
{
    Triangle[MAX_TRIS] tris;
    int tri_count;
    Aabb scene_bounds;
    Aabb centroid_bounds;
}

fn void push_tri(SceneData* sc, Vec4 v0, Vec4 v1, Vec4 v2)
{
    if (sc.tri_count >= MAX_TRIS) return;
    Triangle* t = &sc.tris[sc.tri_count];
    sc.tri_count += 1;
    t.v0 = v0;
    t.v1 = v1;
    t.v2 = v2;
    t.bounds = math3d::aabb_empty();
    math3d::aabb_grow_point(&t.bounds, v0);
    math3d::aabb_grow_point(&t.bounds, v1);
    math3d::aabb_grow_point(&t.bounds, v2);
    t.centroid = (t.bounds.min + t.bounds.max) * 0.5f;

    sc.scene_bounds = math3d::aabb_union(sc.scene_bounds, t.bounds);
    math3d::aabb_grow_point(&sc.centroid_bounds, t.centroid);
}

fn void build_dynamic_scene(SceneData* sc, float anim_phase)
{
    sc.tri_count = 0;
    sc.scene_bounds = math3d::aabb_empty();
    sc.centroid_bounds = math3d::aabb_empty();

    // 1. Deformed terrain wave grid: 20 x 20 quads = 800 triangles
    const int GRID = 20;
    const float SCALE = 0.55f;
    for (int z = 0; z < GRID; z++)
    {
        for (int x = 0; x < GRID; x++)
        {
            float x0 = ((float)x - 10.0f) * SCALE;
            float x1 = ((float)(x + 1) - 10.0f) * SCALE;
            float z0 = ((float)z - 10.0f) * SCALE;
            float z1 = ((float)(z + 1) - 10.0f) * SCALE;

            float y00 = -1.2f + 0.45f * math3d::f32_sin(x0 * 0.8f + anim_phase) * math3d::f32_cos(z0 * 0.7f);
            float y10 = -1.2f + 0.45f * math3d::f32_sin(x1 * 0.8f + anim_phase) * math3d::f32_cos(z0 * 0.7f);
            float y01 = -1.2f + 0.45f * math3d::f32_sin(x0 * 0.8f + anim_phase) * math3d::f32_cos(z1 * 0.7f);
            float y11 = -1.2f + 0.45f * math3d::f32_sin(x1 * 0.8f + anim_phase) * math3d::f32_cos(z1 * 0.7f);

            Vec4 p00 = math3d::vec3(x0, y00, z0);
            Vec4 p10 = math3d::vec3(x1, y10, z0);
            Vec4 p01 = math3d::vec3(x0, y01, z1);
            Vec4 p11 = math3d::vec3(x1, y11, z1);
            push_tri(sc, p00, p10, p11);
            push_tri(sc, p00, p11, p01);
        }
    }

    // 2. Parametric trefoil torus-knot ribbon: 48 segments x 10 rings = 960 triangles
    const int U_SEGS = 48;
    const int V_SEGS = 10;
    const float TWO_PI = 6.2831853f;
    for (int iu = 0; iu < U_SEGS; iu++)
    {
        float u0 = ((float)iu / (float)U_SEGS) * TWO_PI;
        float u1 = ((float)(iu + 1) / (float)U_SEGS) * TWO_PI;

        for (int iv = 0; iv < V_SEGS; iv++)
        {
            float v0 = ((float)iv / (float)V_SEGS) * TWO_PI;
            float v1 = ((float)(iv + 1) / (float)V_SEGS) * TWO_PI;

            Vec4[4] ring;
            for (int corner = 0; corner < 4; corner++)
            {
                float u = (corner == 0 || corner == 3) ? u0 : u1;
                float v = (corner == 0 || corner == 1) ? v0 : v1;
                float ua = u + anim_phase * 0.4f;
                float cx = math3d::f32_sin(ua) + 2.0f * math3d::f32_sin(2.0f * ua);
                float cy = math3d::f32_cos(ua) - 2.0f * math3d::f32_cos(2.0f * ua);
                float cz = -math3d::f32_sin(3.0f * ua);

                float r = 0.36f;
                float px = cx * 0.65f + r * math3d::f32_cos(v) * math3d::f32_cos(ua);
                float py = 1.4f + cy * 0.55f + r * math3d::f32_sin(v);
                float pz = cz * 0.65f + r * math3d::f32_cos(v) * math3d::f32_sin(ua);
                ring[corner] = math3d::vec3(px, py, pz);
            }
            push_tri(sc, ring[0], ring[1], ring[2]);
            push_tri(sc, ring[0], ring[2], ring[3]);
        }
    }

    // 3. Orbiting faceted sphere-clusters (octahedral pyramids): remaining slots up to ~2000 tris
    for (int k = 0; k < 18; k++)
    {
        float ang = (float)k * 0.349065f + anim_phase;
        float rad = 2.8f + 0.6f * math3d::f32_sin(ang * 2.0f);
        Vec4 c = math3d::vec3(rad * math3d::f32_cos(ang), 0.6f + 0.5f * math3d::f32_sin(ang * 3.0f), rad * math3d::f32_sin(ang));
        float s = 0.32f;
        Vec4 top = c + math3d::vec3(0.0f, s, 0.0f);
        Vec4 bot = c - math3d::vec3(0.0f, s, 0.0f);
        Vec4 e0 = c + math3d::vec3(s, 0.0f, 0.0f);
        Vec4 e1 = c + math3d::vec3(0.0f, 0.0f, s);
        Vec4 e2 = c - math3d::vec3(s, 0.0f, 0.0f);
        Vec4 e3 = c - math3d::vec3(0.0f, 0.0f, s);
        push_tri(sc, top, e0, e1);
        push_tri(sc, top, e1, e2);
        push_tri(sc, top, e2, e3);
        push_tri(sc, top, e3, e0);
        push_tri(sc, bot, e1, e0);
        push_tri(sc, bot, e2, e1);
        push_tri(sc, bot, e3, e2);
        push_tri(sc, bot, e0, e3);
    }
}
