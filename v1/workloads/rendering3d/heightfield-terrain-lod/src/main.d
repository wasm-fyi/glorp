module main;

import math3d;
import heightfield;
import quadtree;
import stitcher;
import renderer;

extern(C) @nogc nothrow:

private __gshared Heightfield g_hf = void;
private __gshared Quadtree g_qt = void;
private __gshared TerrainMesh g_mesh = void;
private __gshared Framebuffer g_fb = void;

private ulong fnv1a64_u32(ulong h, uint v) {
    h ^= cast(ulong)v;
    h *= 1099511628211UL;
    return h;
}

ulong benchmark() {
    generate_heightfield(&g_hf);
    build_quadtree(&g_qt, &g_hf);

    ulong h = 14695981039346656037UL;
    float aspect = cast(float)FB_W / cast(float)FB_H;
    float fovy = 55.0f * (PI_F / 180.0f);
    Mat4 proj = mat4_perspective(fovy, aspect, 1.0f, 500.0f);
    float proj_scale = cast(float)FB_H / (2.0f * d_tanf(fovy * 0.5f));

    // Camera 1: elevated overview across twin peaks and central valley
    // Camera 2: low grazing angle with low golden-hour sun for strong horizon self-shadowing
    static immutable float[3][2] cam_eyes = [
        [24.0f, 76.0f, 24.0f],
        [46.0f, 34.0f, 224.0f]
    ];
    static immutable float[3][2] cam_targets = [
        [152.0f, 18.0f, 156.0f],
        [164.0f, 22.0f, 112.0f]
    ];
    static immutable float[3][2] suns = [
        [0.72f, 0.36f, 0.59f],
        [-0.86f, 0.21f, -0.46f]
    ];

    for (int frame = 0; frame < 2; frame++) {
        Vec3 eye = v3(cam_eyes[frame][0], cam_eyes[frame][1], cam_eyes[frame][2]);
        Vec3 target = v3(cam_targets[frame][0], cam_targets[frame][1], cam_targets[frame][2]);
        Vec3 sun_dir = v3_norm(v3(suns[frame][0], suns[frame][1], suns[frame][2]));

        Mat4 view = mat4_look_at(eye, target, v3(0.0f, 1.0f, 0.0f));
        Mat4 vp = mat4_mul(proj, view);
        Frustum fr = extract_frustum(vp);

        select_and_balance_lod(&g_qt, eye, fr, proj_scale, 1.35f);
        build_stitched_mesh(&g_mesh, &g_hf, &g_qt);
        uint topo_sig = verify_crack_free_topology(&g_mesh, &g_qt);

        render_terrain_mesh(&g_fb, &g_mesh, &g_hf, vp, eye, sun_dir);

        h = fnv1a64_u32(h, cast(uint)g_qt.patch_count);
        h = fnv1a64_u32(h, cast(uint)g_mesh.vert_count);
        h = fnv1a64_u32(h, cast(uint)g_mesh.tri_count);
        h = fnv1a64_u32(h, cast(uint)g_mesh.stitch_tris);
        h = fnv1a64_u32(h, cast(uint)g_mesh.skirt_tris);
        h = fnv1a64_u32(h, topo_sig);

        for (int i = 0; i < FB_PIXELS; i++) {
            h = fnv1a64_u32(h, g_fb.rgba[i]);
        }
    }

    return h;
}
