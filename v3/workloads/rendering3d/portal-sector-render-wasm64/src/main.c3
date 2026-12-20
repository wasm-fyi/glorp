module main;

import math3d;
import sector;
import renderer;

fn ulong fnv1a64_u64(ulong h, ulong v) @inline {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

sector::Level g_level;
renderer::Framebuffer g_fb;

fn void render_view(double x, double y, double z, double yaw, int sector_id) {
    renderer::fb_clear(&g_fb, 0xFF0A0C10);
    math3d::Camera cam;
    math3d::camera_init(&cam, x, y, z, yaw, sector_id, (double)renderer::FB_W, (double)renderer::FB_H);
    renderer::ScissorRect root = (renderer::ScissorRect) {
        .x0 = 0,
        .y0 = 0,
        .x1 = renderer::FB_W,
        .y1 = renderer::FB_H,
    };
    renderer::render_sector(&g_fb, &g_level, &cam, sector_id, root, 0);
}

fn bool verify_occlusion_kats(ulong* checksum) {
    // KAT 1: Facing directly South in Sector 0 (away from all portals except solid South wall)
    // Exact occlusion culling must visit ONLY Sector 0 and traverse 0 portals.
    render_view(0.0, 1.7, 3.0, math3d::PI, 0);
    if (g_fb.stats.sectors_visited != 1 || g_fb.stats.portals_traversed != 0) {
        return false;
    }
    *checksum = fnv1a64_u64(*checksum, (ulong)g_fb.stats.wall_pixels);

    // KAT 2: Facing straight North from Entry Hall (Sector 0 -> Rotunda 1 -> Altar 2 -> North Vault 6)
    render_view(0.0, 1.7, 2.0, 0.0, 0);
    if (g_fb.stats.sectors_visited < 4 || g_fb.stats.portals_traversed < 3) {
        return false;
    }
    // Verify West/East wings behind solid walls are NOT visited when looking straight North
    if (g_fb.stats.sector_visit_counts[4] != 0 || g_fb.stats.sector_visit_counts[7] != 0) {
        return false;
    }
    *checksum = fnv1a64_u64(*checksum, (ulong)g_fb.stats.sectors_visited);
    *checksum = fnv1a64_u64(*checksum, (ulong)g_fb.stats.portals_traversed);
    return true;
}

fn ulong benchmark() @export("benchmark") {
    sector::build_architectural_level(&g_level);
    ulong checksum = 14695981039346656037;

    if (!verify_occlusion_kats(&checksum)) {
        return 0xDEAD0001;
    }

    // 6-camera architectural walkthrough spanning main hall, rotunda, wings, and secret passage
    double[6] cam_x = {  0.0,  0.5, -1.2,  6.8, -6.5,  3.8 };
    double[6] cam_y = {  1.7,  1.4,  2.2,  1.9,  1.8,  2.1 };
    double[6] cam_z = {  4.2, 12.0, 19.5, 13.5, 12.5, 19.7 };
    double[6] cam_yaw = { 0.18, -0.45, 0.35, -1.25, 1.42, 1.55 };
    int[6] cam_sec = { 0, 1, 2, 5, 3, 9 };

    for (int f = 0; f < 6; f++) {
        render_view(cam_x[f], cam_y[f], cam_z[f], cam_yaw[f], cam_sec[f]);
        checksum = fnv1a64_u64(checksum, (ulong)g_fb.stats.sectors_visited);
        checksum = fnv1a64_u64(checksum, (ulong)g_fb.stats.portals_traversed);
        checksum = fnv1a64_u64(checksum, (ulong)g_fb.stats.portals_culled);
        checksum = fnv1a64_u64(checksum, (ulong)g_fb.stats.wall_pixels);
        checksum = fnv1a64_u64(checksum, (ulong)g_fb.stats.flat_pixels);

        for (int p = 0; p < renderer::FB_PIXELS; p += 3) {
            checksum = fnv1a64_u64(checksum, (ulong)g_fb.pixels[p]);
        }
    }

    return checksum;
}
