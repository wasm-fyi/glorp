module main;

import metrics;
import frame_gen;

extern(C) @nogc nothrow:

private ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFu;
        h *= 1099511628211UL;
    }
    return h;
}

private double d_abs(double x) {
    return x < 0.0 ? -x : x;
}

private bool verify_psnr_identities() {
    generate_frame_8bit(0, 3, 2);

    // 1. Identical plane -> exact SSE = 0, PSNR = 99.99
    PlaneMetrics idm = evaluate_plane_u8(
        &g_ref8_y[0], Y8_STRIDE, &g_ref8_y[0], Y8_STRIDE, W8, H8, 16, 255.0
    );
    if (idm.sse != 0 || idm.psnr_db != PSNR_INF_DB) return false;

    // 2. Constant delta = 2 across a synthetic 32x32 block -> exact MSE = 4.0, PSNR = 42.1102037... dB
    ubyte[32 * 32] a;
    ubyte[32 * 32] b;
    for (uint i = 0; i < 32 * 32; i++) {
        a[i] = 100;
        b[i] = 102;
    }
    PlaneMetrics dm = evaluate_plane_u8(&a[0], 32, &b[0], 32, 32, 32, 16, 255.0);
    if (dm.sse != 4096UL) return false;
    if (d_abs(dm.mse - 4.0) > 1e-9) return false;
    if (d_abs(dm.psnr_db - 42.11020369539948) > 1e-6) return false;

    return true;
}

ulong benchmark() {
    if (!verify_psnr_identities()) {
        assert(0);
    }

    ulong h = 14695981039346656037UL;

    // Evaluate 10 frames of 8-bit 256x144 YUV420p
    for (uint f = 0; f < 10; f++) {
        uint bad_bx = (f * 3 + 2) % (W8 / 16);
        uint bad_by = (f * 5 + 1) % (H8 / 16);
        generate_frame_8bit(f, bad_bx, bad_by);

        PlaneMetrics ym = evaluate_plane_u8(&g_ref8_y[0], Y8_STRIDE, &g_dist8_y[0], Y8_STRIDE, W8, H8, 16, 255.0);
        PlaneMetrics um = evaluate_plane_u8(&g_ref8_u[0], UV8_STRIDE, &g_dist8_u[0], UV8_STRIDE, W8 / 2, H8 / 2, 8, 255.0);
        PlaneMetrics vm = evaluate_plane_u8(&g_ref8_v[0], UV8_STRIDE, &g_dist8_v[0], UV8_STRIDE, W8 / 2, H8 / 2, 8, 255.0);
        FrameQualityReport rep = combine_yuv420_report(ym, um, vm, 255.0);

        if (ym.worst_bx != bad_bx || ym.worst_by != bad_by) {
            assert(0);
        }

        h = fnv1a64_u64(h, rep.y.sse);
        h = fnv1a64_u64(h, rep.u.sse);
        h = fnv1a64_u64(h, rep.v.sse);
        h = fnv1a64_u64(h, rep.y.worst_block_sse);
        h = fnv1a64_u64(h, (cast(ulong)rep.y.worst_bx << 16) | cast(ulong)rep.y.worst_by);
        h = fnv1a64_u64(h, cast(ulong)(rep.yuv_psnr_db * 100000.0 + 0.5));
        h = fnv1a64_u64(h, cast(ulong)(rep.combined_psnr_db * 100000.0 + 0.5));
    }

    // Evaluate 6 frames of 10-bit 128x96 YUV420p
    for (uint f = 0; f < 6; f++) {
        generate_frame_10bit(f);
        PlaneMetrics ym = evaluate_plane_u16(&g_ref10_y[0], Y10_STRIDE, &g_dist10_y[0], Y10_STRIDE, W10, H10, 16, 1023.0);
        PlaneMetrics um = evaluate_plane_u16(&g_ref10_u[0], UV10_STRIDE, &g_dist10_u[0], UV10_STRIDE, W10 / 2, H10 / 2, 8, 1023.0);
        PlaneMetrics vm = evaluate_plane_u16(&g_ref10_v[0], UV10_STRIDE, &g_dist10_v[0], UV10_STRIDE, W10 / 2, H10 / 2, 8, 1023.0);
        FrameQualityReport rep = combine_yuv420_report(ym, um, vm, 1023.0);

        h = fnv1a64_u64(h, rep.y.sse);
        h = fnv1a64_u64(h, rep.u.sse);
        h = fnv1a64_u64(h, rep.v.sse);
        h = fnv1a64_u64(h, cast(ulong)(rep.yuv_psnr_db * 100000.0 + 0.5));
        h = fnv1a64_u64(h, cast(ulong)(rep.combined_psnr_db * 100000.0 + 0.5));
    }

    return h;
}
