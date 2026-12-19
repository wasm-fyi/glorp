module main;

import optics;

char[optics::FRAME_BYTES] g_src;
char[optics::FRAME_BYTES] g_aberrated;
char[optics::FRAME_BYTES] g_corrected;
optics::LensOptics g_opt;

fn ulong fnv1a64_u64(ulong h, ulong v) @inline {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn bool verify_kat() {
    // Neutral uniform white frame: center gain ~ 1.0, corner significantly darker
    for (int i = 0; i < optics::FRAME_BYTES; i += 4) {
        g_src[i + 0] = 220;
        g_src[i + 1] = 220;
        g_src[i + 2] = 220;
        g_src[i + 3] = 255;
    }

    optics::build_optics_lut(&g_opt, optics::FRAME_W, optics::FRAME_H, -0.35f, -0.15f, 0.45f, 1.022f, 0.978f, 0.010f, -0.010f);
    optics::apply_vignette_ca(&g_src[0], &g_aberrated[0], optics::FRAME_W, optics::FRAME_H, &g_opt, 0);

    int cx = optics::FRAME_W / 2;
    int cy = optics::FRAME_H / 2;
    int center_p = (cy * optics::FRAME_W + cx) * 4;
    int corner_p = 0;
    if ((int)(uint)g_aberrated[center_p + 1] < 214) return false;
    if ((int)(uint)g_aberrated[corner_p + 1] > 140) return false;

    // Neutral high-contrast chart: forward CA creates R-B fringes; inverse correction reduces them
    optics::synth_test_frame(&g_src[0], optics::FRAME_W, optics::FRAME_H, 0);
    optics::OpticsStats st_fwd = optics::apply_vignette_ca(&g_src[0], &g_aberrated[0], optics::FRAME_W, optics::FRAME_H, &g_opt, 0);
    optics::OpticsStats st_cor = optics::apply_vignette_ca(&g_aberrated[0], &g_corrected[0], optics::FRAME_W, optics::FRAME_H, &g_opt, 1);

    if (st_fwd.chroma_fringe_sum < 10000) return false;
    if (st_cor.chroma_fringe_sum >= st_fwd.chroma_fringe_sum) return false;
    return true;
}

fn ulong benchmark() @export("benchmark") {
    if (!verify_kat()) return 0xDEAD0001;

    float[4] k1_arr = { -0.32f, -0.48f, -0.18f, -0.40f };
    float[4] k2_arr = { -0.12f, -0.22f, -0.05f, -0.16f };
    float[4] cos4_arr = { 0.40f, 0.55f, 0.25f, 0.48f };
    float[4] sr_arr = { 1.018f, 1.028f, 1.012f, 0.985f };
    float[4] sb_arr = { 0.982f, 0.972f, 0.988f, 1.015f };

    ulong h = 14695981039346656037;

    for (int f = 0; f < 6; f++) {
        int p_idx = f & 3;
        optics::synth_test_frame(&g_src[0], optics::FRAME_W, optics::FRAME_H, f);
        optics::build_optics_lut(
            &g_opt, optics::FRAME_W, optics::FRAME_H,
            k1_arr[p_idx], k2_arr[p_idx], cos4_arr[p_idx],
            sr_arr[p_idx], sb_arr[p_idx], 0.008f, -0.008f
        );

        optics::OpticsStats st_sim = optics::apply_vignette_ca(&g_src[0], &g_aberrated[0], optics::FRAME_W, optics::FRAME_H, &g_opt, 0);
        optics::OpticsStats st_fix = optics::apply_vignette_ca(&g_aberrated[0], &g_corrected[0], optics::FRAME_W, optics::FRAME_H, &g_opt, 1);

        h = fnv1a64_u64(h, st_sim.chroma_fringe_sum);
        h = fnv1a64_u64(h, st_sim.luma_sum);
        h = fnv1a64_u64(h, st_fix.chroma_fringe_sum);
        h = fnv1a64_u64(h, st_fix.luma_sum);
        h = fnv1a64_u64(h, (ulong)st_fix.clamped_pixels);

        for (int i = 0; i < optics::FRAME_BYTES; i += 16) {
            ulong v = (ulong)(uint)g_corrected[i] |
                      ((ulong)(uint)g_corrected[i + 1] << 8) |
                      ((ulong)(uint)g_corrected[i + 2] << 16) |
                      ((ulong)(uint)g_aberrated[i + 4] << 24);
            h = fnv1a64_u64(h, v);
        }
    }

    return h;
}
