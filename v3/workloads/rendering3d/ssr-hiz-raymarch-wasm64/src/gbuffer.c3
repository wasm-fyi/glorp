module gbuffer;

const int IMG_W = 128;
const int IMG_H = 96;
const int PIXELS = IMG_W * IMG_H;

const float NEAR_Z = 0.25f;
const float FAR_Z  = 24.0f;
const float TAN_HALF_FOV_Y = 0.52f;
const float ASPECT = (float)IMG_W / (float)IMG_H;

alias Vec4 = float[<4>];

struct GBuffer {
    float[PIXELS] depth;      // Normalized linear depth [0..1] in (z - NEAR) / (FAR - NEAR)
    Vec4[PIXELS]  view_pos;   // View-space position (camera looks down -Z)
    Vec4[PIXELS]  view_nrm;   // View-space normal
    Vec4[PIXELS]  lit_color;  // Direct lit HDR radiance
    float[PIXELS] roughness;
}

fn float sqrt_f(float x) @inline
{
    if (x <= 0.0f) return 0.0f;
    return $$sqrt(x);
}

fn float abs_f(float x) @inline
{
    return x < 0.0f ? -x : x;
}

fn float clamp_f(float x, float lo, float hi) @inline
{
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

fn float dot3(Vec4 a, Vec4 b) @inline
{
    Vec4 p = a * b;
    return p[0] + p[1] + p[2];
}

fn Vec4 norm3(Vec4 v) @inline
{
    float l2 = dot3(v, v);
    if (l2 <= 1e-18f) return { 0.0f, 1.0f, 0.0f, 0.0f };
    float inv = 1.0f / sqrt_f(l2);
    return { v[0] * inv, v[1] * inv, v[2] * inv, 0.0f };
}

fn Vec4 project_to_screen(Vec4 vp) @inline
{
    float z_eye = -vp[2];
    if (z_eye < 0.05f) z_eye = 0.05f;
    float ndc_x = vp[0] / (z_eye * TAN_HALF_FOV_Y * ASPECT);
    float ndc_y = vp[1] / (z_eye * TAN_HALF_FOV_Y);
    float u = 0.5f * (ndc_x + 1.0f);
    float v = 0.5f * (1.0f - ndc_y);
    float d = (z_eye - NEAR_Z) / (FAR_Z - NEAR_Z);
    return { u, v, d, z_eye };
}

fn bool intersect_box(Vec4 ro, Vec4 rd, Vec4 bmin, Vec4 bmax, float* out_t, Vec4* out_n)
{
    float tmin = 0.01f;
    float tmax = 1000.0f;
    int ax_hit = 0;
    float sgn_hit = 1.0f;

    for (int ax = 0; ax < 3; ax++)
    {
        float o = ro[ax];
        float d = rd[ax];
        float lo = bmin[ax];
        float hi = bmax[ax];
        if (abs_f(d) < 1e-7f)
        {
            if (o < lo || o > hi) return false;
        }
        else
        {
            float inv = 1.0f / d;
            float t0 = (lo - o) * inv;
            float t1 = (hi - o) * inv;
            float sgn = -1.0f;
            if (t0 > t1) { float tmp = t0; t0 = t1; t1 = tmp; sgn = 1.0f; }
            if (t0 > tmin) { tmin = t0; ax_hit = ax; sgn_hit = sgn; }
            if (t1 < tmax) { tmax = t1; }
            if (tmin > tmax) return false;
        }
    }

    *out_t = tmin;
    Vec4 n = { 0.0f, 0.0f, 0.0f, 0.0f };
    n[ax_hit] = sgn_hit;
    *out_n = n;
    return true;
}

fn void build_gbuffer(GBuffer* gb)
{
    Vec4 light_dir = norm3({ 0.4f, 0.8f, 0.45f, 0.0f });

    for (int y = 0; y < IMG_H; y++)
    {
        float ndc_y = 1.0f - 2.0f * ((float)y + 0.5f) / (float)IMG_H;
        for (int x = 0; x < IMG_W; x++)
        {
            float ndc_x = 2.0f * ((float)x + 0.5f) / (float)IMG_W - 1.0f;
            // Camera at origin in view space looking down -Z
            Vec4 rd = norm3({ ndc_x * TAN_HALF_FOV_Y * ASPECT, ndc_y * TAN_HALF_FOV_Y, -1.0f, 0.0f });
            Vec4 ro = { 0.0f, 0.0f, 0.0f, 1.0f };

            float best_t = 1e10f;
            Vec4 hit_n = { 0.0f, 0.0f, 1.0f, 0.0f };
            Vec4 albedo = { 0.06f, 0.08f, 0.12f, 1.0f };
            Vec4 emissive = { 0.0f, 0.0f, 0.0f, 0.0f };
            float rough = 0.85f;

            // 1. Glossy wet corridor floor at y = -1.15
            if (rd[1] < -1e-4f)
            {
                float tf = (-1.15f - ro[1]) / rd[1];
                if (tf > 0.1f && tf < FAR_Z && tf < best_t)
                {
                    Vec4 p = ro + rd * tf;
                    if (abs_f(p[0]) < 4.5f && p[2] < -0.5f && p[2] > -18.0f)
                    {
                        best_t = tf;
                        hit_n = { 0.0f, 1.0f, 0.0f, 0.0f };
                        int tx = (int)(p[0] * 1.5f + 20.0f);
                        int tz = (int)(p[2] * 1.5f + 40.0f);
                        bool alt = ((tx + tz) & 1) == 0;
                        albedo = alt ? (Vec4){ 0.22f, 0.24f, 0.28f, 1.0f } : (Vec4){ 0.10f, 0.12f, 0.15f, 1.0f };
                        rough = alt ? 0.06f : 0.22f;
                    }
                }
            }

            // 2. Ceiling at y = +1.85 with bright cyan & amber light strips
            if (rd[1] > 1e-4f)
            {
                float tc = (1.85f - ro[1]) / rd[1];
                if (tc > 0.1f && tc < FAR_Z && tc < best_t)
                {
                    Vec4 p = ro + rd * tc;
                    if (abs_f(p[0]) < 4.5f && p[2] < -0.5f && p[2] > -18.0f)
                    {
                        best_t = tc;
                        hit_n = { 0.0f, -1.0f, 0.0f, 0.0f };
                        albedo = { 0.25f, 0.26f, 0.30f, 1.0f };
                        rough = 0.70f;
                        if (abs_f(p[0] + 1.2f) < 0.28f && p[2] > -12.0f)
                        {
                            emissive = { 0.4f, 3.2f, 4.2f, 0.0f };
                        }
                        else if (abs_f(p[0] - 1.2f) < 0.28f && p[2] > -12.0f)
                        {
                            emissive = { 4.2f, 2.2f, 0.5f, 0.0f };
                        }
                    }
                }
            }

            // 3. Back wall at z = -11.5 with glowing geometric bands
            if (rd[2] < -1e-4f)
            {
                float tb = (-11.5f - ro[2]) / rd[2];
                if (tb > 0.1f && tb < FAR_Z && tb < best_t)
                {
                    Vec4 p = ro + rd * tb;
                    if (abs_f(p[0]) < 4.5f && p[1] >= -1.15f && p[1] <= 1.85f)
                    {
                        best_t = tb;
                        hit_n = { 0.0f, 0.0f, 1.0f, 0.0f };
                        albedo = { 0.38f, 0.36f, 0.42f, 1.0f };
                        rough = 0.65f;
                        if (abs_f(p[1] - 0.35f) < 0.24f && abs_f(p[0]) < 2.2f)
                        {
                            emissive = { 3.8f, 0.6f, 1.6f, 0.0f };
                        }
                    }
                }
            }

            // 4. Two reflective architectural pillars in corridor
            float tbox;
            Vec4 nbox;
            if (intersect_box(ro, rd, { -2.2f, -1.15f, -6.2f, 0.0f }, { -1.35f, 1.85f, -5.2f, 0.0f }, &tbox, &nbox))
            {
                if (tbox < best_t)
                {
                    best_t = tbox;
                    hit_n = nbox;
                    albedo = { 0.78f, 0.28f, 0.18f, 1.0f };
                    emissive = { 0.0f, 0.0f, 0.0f, 0.0f };
                    rough = 0.28f;
                }
            }
            if (intersect_box(ro, rd, { 1.35f, -1.15f, -7.8f, 0.0f }, { 2.2f, 1.85f, -6.8f, 0.0f }, &tbox, &nbox))
            {
                if (tbox < best_t)
                {
                    best_t = tbox;
                    hit_n = nbox;
                    albedo = { 0.18f, 0.62f, 0.76f, 1.0f };
                    emissive = { 0.0f, 0.0f, 0.0f, 0.0f };
                    rough = 0.24f;
                }
            }

            // 5. Central chrome-gold plinth box
            if (intersect_box(ro, rd, { -0.55f, -1.15f, -4.6f, 0.0f }, { 0.55f, -0.05f, -3.5f, 0.0f }, &tbox, &nbox))
            {
                if (tbox < best_t)
                {
                    best_t = tbox;
                    hit_n = nbox;
                    albedo = { 0.85f, 0.72f, 0.30f, 1.0f };
                    emissive = { 0.0f, 0.0f, 0.0f, 0.0f };
                    rough = 0.14f;
                }
            }

            int idx = y * IMG_W + x;
            if (best_t < 1e9f)
            {
                Vec4 vp = rd * best_t;
                float z_eye = -vp[2];
                float d = clamp_f((z_eye - NEAR_Z) / (FAR_Z - NEAR_Z), 0.0f, 1.0f);
                gb.depth[idx] = d;
                gb.view_pos[idx] = vp;
                gb.view_nrm[idx] = hit_n;
                gb.roughness[idx] = rough;
                float ndotl = clamp_f(dot3(hit_n, light_dir), 0.0f, 1.0f);
                Vec4 lit = albedo * (0.28f + 0.95f * ndotl) + emissive;
                gb.lit_color[idx] = lit;
            }
            else
            {
                gb.depth[idx] = 1.0f;
                gb.view_pos[idx] = rd * FAR_Z;
                gb.view_nrm[idx] = { 0.0f, 0.0f, 1.0f, 0.0f };
                gb.roughness[idx] = 1.0f;
                gb.lit_color[idx] = { 0.05f, 0.07f, 0.11f, 1.0f };
            }
        }
    }
}
