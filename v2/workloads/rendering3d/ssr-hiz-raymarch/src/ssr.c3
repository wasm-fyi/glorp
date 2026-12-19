module ssr;
import gbuffer;
import hiz;

struct SSRStats {
    uint hits;
    uint skipped_cells;
    uint total_steps;
    float refl_energy;
}

fn float cos_f(float x_in) @inline
{
    const float PI = 3.1415926535897932f;
    const float TWO_PI = 6.2831853071795865f;
    int turns = (int)(x_in / TWO_PI);
    float x = x_in - (float)turns * TWO_PI;
    if (x > PI) x -= TWO_PI;
    if (x < -PI) x += TWO_PI;
    float sgn = 1.0f;
    if (x > PI * 0.5f) { x = PI - x; sgn = -1.0f; }
    else if (x < -PI * 0.5f) { x = -PI - x; sgn = -1.0f; }
    float x2 = x * x;
    return sgn * (1.0f + x2 * (-0.5f + x2 * (0.041666667f - x2 * 0.0013888889f)));
}

fn float sin_f(float x) @inline
{
    return cos_f(x - 1.5707963267948966f);
}

fn gbuffer::Vec4 cross3(gbuffer::Vec4 a, gbuffer::Vec4 b) @inline
{
    return {
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
        0.0f
    };
}

fn gbuffer::Vec4 jitter_normal_ggx(gbuffer::Vec4 n, float rough, int px, int py, int sample_idx) @inline
{
    // Deterministic R2 quasi-random sequence + GGX importance sample tangent perturbation
    uint seed = (uint)(px * 73856093 ^ py * 19349663 ^ sample_idx * 83492791);
    float u1 = (float)(seed & 0x3FFu) / 1024.0f;
    float u2 = (float)((seed >> 10) & 0x3FFu) / 1024.0f;
    float a = rough * rough;
    float cos_theta = gbuffer::sqrt_f((1.0f - u1) / (1.0f + (a * a - 1.0f) * u1 + 1e-5f));
    float sin_theta = gbuffer::sqrt_f(gbuffer::clamp_f(1.0f - cos_theta * cos_theta, 0.0f, 1.0f));
    float phi = 6.2831853071f * u2;

    gbuffer::Vec4 up = gbuffer::abs_f(n[1]) < 0.99f ? (gbuffer::Vec4){ 0.0f, 1.0f, 0.0f, 0.0f } : (gbuffer::Vec4){ 1.0f, 0.0f, 0.0f, 0.0f };
    gbuffer::Vec4 tx = gbuffer::norm3(cross3(up, n));
    gbuffer::Vec4 ty = cross3(n, tx);

    gbuffer::Vec4 h = tx * (cos_f(phi) * sin_theta) + ty * (sin_f(phi) * sin_theta) + n * cos_theta;
    return gbuffer::norm3(h);
}

fn bool hiz_raymarch(
    hiz::HiZPyramid* hz,
    gbuffer::Vec4 origin_ss,
    gbuffer::Vec4 dir_ss,
    int* out_u,
    int* out_v,
    uint* io_steps,
    uint* io_skipped
)
{
    const float DEPTH_THICKNESS = 0.042f;
    const int MAX_STEPS = 48;

    if (gbuffer::abs_f(dir_ss[0]) < 1e-6f && gbuffer::abs_f(dir_ss[1]) < 1e-6f) return false;

    float sx = dir_ss[0] >= 0.0f ? 1.0f : -1.0f;
    float sy = dir_ss[1] >= 0.0f ? 1.0f : -1.0f;

    // Step off starting texel to prevent self-intersection
    float inv_w0 = 1.0f / (float)gbuffer::IMG_W;
    float inv_h0 = 1.0f / (float)gbuffer::IMG_H;
    float step_t = 1.5f * (inv_w0 < inv_h0 ? inv_w0 : inv_h0);
    float norm_xy = gbuffer::sqrt_f(dir_ss[0] * dir_ss[0] + dir_ss[1] * dir_ss[1]);
    float t0 = step_t / (norm_xy + 1e-6f);
    gbuffer::Vec4 pos = origin_ss + dir_ss * t0;

    int mip = 1;
    for (int iter = 0; iter < MAX_STEPS; iter++)
    {
        *io_steps += 1;
        if (pos[0] <= 0.001f || pos[0] >= 0.999f || pos[1] <= 0.001f || pos[1] >= 0.999f || pos[2] <= 0.0f || pos[2] >= 1.0f)
        {
            return false;
        }

        int mw = hz.mip_w[mip];
        int mh = hz.mip_h[mip];
        int cx = (int)(pos[0] * (float)mw);
        int cy = (int)(pos[1] * (float)mh);
        if (cx < 0) cx = 0;
        if (cx >= mw) cx = mw - 1;
        if (cy < 0) cy = 0;
        if (cy >= mh) cy = mh - 1;

        float cell_min_z = hiz::sample_hiz(hz, mip, cx, cy);

        if (pos[2] < cell_min_z)
        {
            // Ray is strictly in front of cell's min depth: jump to next cell boundary and ascend mip!
            float next_x = ((float)cx + (sx > 0.0f ? 1.0005f : -0.0005f)) / (float)mw;
            float next_y = ((float)cy + (sy > 0.0f ? 1.0005f : -0.0005f)) / (float)mh;

            float tx = (gbuffer::abs_f(dir_ss[0]) > 1e-7f) ? ((next_x - pos[0]) / dir_ss[0]) : 1e9f;
            float ty = (gbuffer::abs_f(dir_ss[1]) > 1e-7f) ? ((next_y - pos[1]) / dir_ss[1]) : 1e9f;
            float dt = tx < ty ? tx : ty;
            if (dt < 1e-4f) dt = 1e-4f;

            pos += dir_ss * dt;
            if (mip > 0) *io_skipped += (uint)(1 << mip);
            if (mip < hiz::MAX_MIP - 1) mip++;
        }
        else
        {
            // Ray is behind cell's min depth
            if (mip == 0)
            {
                if (pos[2] - cell_min_z < DEPTH_THICKNESS && cell_min_z < 0.995f)
                {
                    *out_u = cx;
                    *out_v = cy;
                    return true;
                }
                // Passed behind thin surface -> advance 1 texel at mip 0
                float dt_tex = inv_w0 / (norm_xy + 1e-6f);
                pos += dir_ss * dt_tex;
            }
            else
            {
                mip--;
            }
        }
    }
    return false;
}

fn SSRStats run_ssr_pass(gbuffer::GBuffer* gb, hiz::HiZPyramid* hz, gbuffer::Vec4* out_hdr)
{
    SSRStats stats = {};

    for (int y = 0; y < gbuffer::IMG_H; y++)
    {
        for (int x = 0; x < gbuffer::IMG_W; x++)
        {
            int idx = y * gbuffer::IMG_W + x;
            gbuffer::Vec4 base = gb.lit_color[idx];
            float rough = gb.roughness[idx];
            float d = gb.depth[idx];

            if (d >= 0.995f || rough >= 0.50f)
            {
                out_hdr[idx] = base;
                continue;
            }

            gbuffer::Vec4 vp = gb.view_pos[idx];
            gbuffer::Vec4 vn = gb.view_nrm[idx];
            gbuffer::Vec4 vdir = gbuffer::norm3(vp); // From camera to surface

            gbuffer::Vec4 refl_accum = { 0.0f, 0.0f, 0.0f, 0.0f };
            int hit_samples = 0;

            for (int s = 0; s < 2; s++)
            {
                gbuffer::Vec4 h = jitter_normal_ggx(vn, rough, x, y, s);
                float vdh = gbuffer::dot3(vdir, h);
                gbuffer::Vec4 rdir = gbuffer::norm3(vdir - h * (2.0f * vdh));

                // Ray-march forward in view space (clamp end point before z=0 behind camera)
                float march_len = 6.5f;
                if (rdir[2] > 0.05f)
                {
                    float max_t = (-vp[2] - 0.35f) / rdir[2];
                    if (max_t < march_len) march_len = max_t;
                }
                if (march_len <= 0.1f) continue;

                gbuffer::Vec4 p0_ss = gbuffer::project_to_screen(vp);
                gbuffer::Vec4 p1_ss = gbuffer::project_to_screen(vp + rdir * march_len);
                gbuffer::Vec4 dir_ss = p1_ss - p0_ss;
                dir_ss[3] = 0.0f;

                int hu = 0;
                int hv = 0;
                if (hiz_raymarch(hz, p0_ss, dir_ss, &hu, &hv, &stats.total_steps, &stats.skipped_cells))
                {
                    float edge_u = 1.0f - gbuffer::abs_f((float)hu / (float)gbuffer::IMG_W * 2.0f - 1.0f);
                    float edge_v = 1.0f - gbuffer::abs_f((float)hv / (float)gbuffer::IMG_H * 2.0f - 1.0f);
                    float fade = gbuffer::clamp_f((edge_u < edge_v ? edge_u : edge_v) * 5.0f, 0.0f, 1.0f);
                    gbuffer::Vec4 sample_col = gb.lit_color[hv * gbuffer::IMG_W + hu];
                    refl_accum += sample_col * fade;
                    hit_samples++;
                    stats.hits++;
                }
            }

            if (hit_samples > 0)
            {
                float ndotv = gbuffer::clamp_f(-gbuffer::dot3(vn, vdir), 0.0f, 1.0f);
                float om = 1.0f - ndotv;
                float fresnel = 0.04f + 0.96f * (om * om * om * om * om);
                float gloss = 1.0f - rough;
                gbuffer::Vec4 rcol = refl_accum * (0.5f * fresnel * gloss);
                stats.refl_energy += rcol[0] + rcol[1] + rcol[2];
                out_hdr[idx] = base + rcol;
            }
            else
            {
                out_hdr[idx] = base;
            }
        }
    }
    return stats;
}
