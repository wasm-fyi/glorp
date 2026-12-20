module mesh_deform;
import math3d;

const int GRID_W = 33;
const int GRID_H = 33;
const int N_VERTS = GRID_W * GRID_H; // 1089
const int N_QUADS = (GRID_W - 1) * (GRID_H - 1); // 1024
const int N_TRIS = N_QUADS * 2; // 2048

struct ClothMesh
{
    Vec4[N_VERTS] pos;
    Vec4[N_VERTS] prev_pos;
    bool[N_VERTS] pinned;
    int[N_TRIS] tri_v0;
    int[N_TRIS] tri_v1;
    int[N_TRIS] tri_v2;
}

fn void mesh_init(ClothMesh* m)
{
    float spacing = 0.12f;
    for (int y = 0; y < GRID_H; y++)
    {
        for (int x = 0; x < GRID_W; x++)
        {
            int idx = y * GRID_W + x;
            float fx = ((float)x - 16.0f) * spacing;
            float fy = 3.8f - (float)y * spacing * 0.65f;
            float fz = ((float)y - 16.0f) * spacing * 0.55f + 0.04f * ((x & 1) ? 1.0f : -1.0f);
            m.pos[idx] = math3d::vec3(fx, fy, fz);
            m.prev_pos[idx] = m.pos[idx];
            m.pinned[idx] = (y == 0) && ((x % 4) == 0);
        }
    }

    int t = 0;
    for (int y = 0; y < GRID_H - 1; y++)
    {
        for (int x = 0; x < GRID_W - 1; x++)
        {
            int i00 = y * GRID_W + x;
            int i10 = i00 + 1;
            int i01 = i00 + GRID_W;
            int i11 = i01 + 1;

            m.tri_v0[t] = i00; m.tri_v1[t] = i10; m.tri_v2[t] = i11; t++;
            m.tri_v0[t] = i00; m.tri_v1[t] = i11; m.tri_v2[t] = i01; t++;
        }
    }
}

fn void solve_spring(ClothMesh* m, int a, int b, float rest_len, float stiffness) @inline
{
    Vec4 pa = m.pos[a];
    Vec4 pb = m.pos[b];
    Vec4 d = pb - pa;
    float dist = math3d::vec3_len(d);
    if (dist < 1e-6f) return;
    float diff = (dist - rest_len) / dist;
    Vec4 corr = d * math3d::vec4_splat(diff * stiffness);

    bool pa_pin = m.pinned[a];
    bool pb_pin = m.pinned[b];
    if (!pa_pin && !pb_pin)
    {
        Vec4 half = corr * math3d::vec4_splat(0.5f);
        m.pos[a] = pa + half;
        m.pos[b] = pb - half;
    }
    else if (!pa_pin)
    {
        m.pos[a] = pa + corr;
    }
    else if (!pb_pin)
    {
        m.pos[b] = pb - corr;
    }
}

fn void mesh_deform_step(ClothMesh* m, int frame)
{
    float dt = 1.0f / 60.0f;
    float dt2 = dt * dt;
    float damping = 0.985f;

    // Deterministic spatially varying wind + gravity
    float phase = (float)frame * 0.27f;
    for (int i = 0; i < N_VERTS; i++)
    {
        if (m.pinned[i]) continue;
        Vec4 cur = m.pos[i];
        Vec4 prev = m.prev_pos[i];
        Vec4 vel = (cur - prev) * math3d::vec4_splat(damping);

        int gx = i % GRID_W;
        int gy = i / GRID_W;
        float wind_x = 3.2f * ((float)((gx + frame) % 7) - 3.0f) * 0.3f;
        float wind_z = 6.5f + 2.5f * ((float)((gy * 3 + frame) % 5) - 2.0f) * 0.4f + phase * 0.1f;
        Vec4 acc = math3d::vec3(wind_x, -9.81f, wind_z);

        m.prev_pos[i] = cur;
        m.pos[i] = cur + vel + acc * math3d::vec4_splat(dt2);
    }

    // 3 Gauss-Seidel structural + shear constraint passes
    float rest_struct = 0.12f;
    float rest_diag = 0.12f * 1.41421356f;
    for (int iter = 0; iter < 3; iter++)
    {
        for (int y = 0; y < GRID_H; y++)
        {
            for (int x = 0; x < GRID_W; x++)
            {
                int idx = y * GRID_W + x;
                if (x + 1 < GRID_W) solve_spring(m, idx, idx + 1, rest_struct, 0.85f);
                if (y + 1 < GRID_H) solve_spring(m, idx, idx + GRID_W, rest_struct, 0.85f);
                if (x + 1 < GRID_W && y + 1 < GRID_H)
                {
                    solve_spring(m, idx, idx + GRID_W + 1, rest_diag, 0.45f);
                    solve_spring(m, idx + 1, idx + GRID_W, rest_diag, 0.45f);
                }
            }
        }
    }

    // Sphere collider push-out (causes dynamic cloth draping & folding)
    Vec4 sphere_c = math3d::vec3(0.15f, 1.9f, 0.6f);
    float sphere_r = 0.85f;
    for (int i = 0; i < N_VERTS; i++)
    {
        if (m.pinned[i]) continue;
        Vec4 d = m.pos[i] - sphere_c;
        float dist = math3d::vec3_len(d);
        if (dist < sphere_r && dist > 1e-6f)
        {
            m.pos[i] = sphere_c + d * math3d::vec4_splat(sphere_r / dist);
        }
    }
}
