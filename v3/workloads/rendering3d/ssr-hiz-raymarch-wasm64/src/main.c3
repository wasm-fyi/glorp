module main;
import gbuffer;
import hiz;
import ssr;

gbuffer::GBuffer g_gb;
hiz::HiZPyramid g_hiz;
gbuffer::Vec4[gbuffer::PIXELS] g_out_hdr;
char[gbuffer::PIXELS * 4] g_rgba;

fn ulong mix64(ulong x_in) @inline
{
    ulong x = x_in + 0x9e3779b97f4a7c15;
    x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9;
    x = (x ^ (x >> 27)) * 0x94d049bb133111eb;
    return x ^ (x >> 31);
}

fn ulong verify_hiz_invariant(hiz::HiZPyramid* hz)
{
    // Verify conservative min-depth invariant across mip levels 1..3
    for (int lvl = 1; lvl <= 3; lvl++)
    {
        int w = hz.mip_w[lvl];
        int h = hz.mip_h[lvl];
        int pw = hz.mip_w[lvl - 1];
        int off = hz.mip_offset[lvl];
        int poff = hz.mip_offset[lvl - 1];
        for (int y = 0; y < h; y++)
        {
            for (int x = 0; x < w; x++)
            {
                float parent = hz.data[off + y * w + x];
                float c00 = hz.data[poff + (y * 2) * pw + (x * 2)];
                float c10 = hz.data[poff + (y * 2) * pw + (x * 2 + 1)];
                if (parent > c00 + 1e-6f || parent > c10 + 1e-6f)
                {
                    return 0xDEAD0001;
                }
            }
        }
    }
    return 0;
}

fn ulong benchmark() @export("benchmark")
{
    gbuffer::build_gbuffer(&g_gb);
    hiz::build_hiz_pyramid(&g_hiz, &g_gb);

    ulong err = verify_hiz_invariant(&g_hiz);
    if (err != 0) return err;

    ssr::SSRStats stats = ssr::run_ssr_pass(&g_gb, &g_hiz, &g_out_hdr[0]);
    if (stats.hits < 800 || stats.skipped_cells < 1000)
    {
        return 0xDEAD0002;
    }

    // Tone-map & pack RGBA8 via saturating float-to-int
    for (int i = 0; i < gbuffer::PIXELS; i++)
    {
        gbuffer::Vec4 c = g_out_hdr[i];
        gbuffer::Vec4 tm = c / (c + 1.0f);
        gbuffer::Vec4 gam = {
            gbuffer::sqrt_f(gbuffer::clamp_f(tm[0], 0.0f, 1.0f)),
            gbuffer::sqrt_f(gbuffer::clamp_f(tm[1], 0.0f, 1.0f)),
            gbuffer::sqrt_f(gbuffer::clamp_f(tm[2], 0.0f, 1.0f)),
            1.0f
        };
        int p = i * 4;
        g_rgba[p + 0] = (char)(int)gbuffer::clamp_f(gam[0] * 255.0f, 0.0f, 255.0f);
        g_rgba[p + 1] = (char)(int)gbuffer::clamp_f(gam[1] * 255.0f, 0.0f, 255.0f);
        g_rgba[p + 2] = (char)(int)gbuffer::clamp_f(gam[2] * 255.0f, 0.0f, 255.0f);
        g_rgba[p + 3] = (char)255;
    }

    ulong h = 0x53535248495A3332; // "SSRHIZ32"
    for (int p = 0; p + 8 <= gbuffer::PIXELS * 4; p += 8)
    {
        ulong word = (ulong)(uint)g_rgba[p + 0] |
                     ((ulong)(uint)g_rgba[p + 1] << 8) |
                     ((ulong)(uint)g_rgba[p + 2] << 16) |
                     ((ulong)(uint)g_rgba[p + 3] << 24) |
                     ((ulong)(uint)g_rgba[p + 4] << 32) |
                     ((ulong)(uint)g_rgba[p + 5] << 40) |
                     ((ulong)(uint)g_rgba[p + 6] << 48) |
                     ((ulong)(uint)g_rgba[p + 7] << 56);
        h = mix64(h ^ word);
    }
    h = mix64(h ^ (ulong)stats.hits);
    h = mix64(h ^ (ulong)stats.skipped_cells);
    h = mix64(h ^ (ulong)(long)(stats.refl_energy * 100.0f));
    return h;
}
