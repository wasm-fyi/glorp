module main;

import math3d;
import ribbon;

extern(C) @nogc nothrow:

private ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 0x100000001b3UL;
    }
    return h;
}

private ulong quant_vec(Vec3 v) {
    long qx = cast(long)(v.x * 1024.0);
    long qy = cast(long)(v.y * 1024.0);
    long qz = cast(long)(v.z * 1024.0);
    return (cast(ulong)qx * 73856093UL) ^ (cast(ulong)qy * 19349663UL) ^ (cast(ulong)qz * 83492791UL);
}

private SplineRingBuffer g_ring;
private RibbonMesh g_mesh;

private bool verify_ribbon_kats(ref ulong checksum) {
    // KAT 1: S-curve inflection point test (twist-free Bishop frame must not flip!)
    ring_reset(g_ring);
    for (uint i = 0; i < 16; i++) {
        double t = -1.5 + 3.0 * (cast(double)i / 15.0);
        // Cubic S-curve y = x^3 - x has inflection point at t=0 where curvature = 0
        Vec3 pos = Vec3(t, 0.25 * (t * t * t - t), 0.1 * t * t);
        ring_push(g_ring, pos, 0.35, cast(double)i * 0.05);
    }

    Vec3 cam = Vec3(0.0, 2.5, -4.0);
    build_ribbon_strip(g_ring, 4, false, cam, g_mesh);
    if (g_mesh.num_verts < 60 || g_mesh.min_frame_dot < 0.75) {
        return false;
    }

    // Check orthonormal vertex normals
    for (uint v = 0; v < g_mesh.num_verts; v++) {
        double nl = v_len(g_mesh.verts[v].normal);
        if (fabs_d(nl - 1.0) > 1e-4) return false;
    }

    // KAT 2: Ring buffer wrap-around after > RING_CAP pushes preserves FIFO chronological tail
    ring_reset(g_ring);
    for (uint i = 0; i < RING_CAP + 12; i++) {
        ring_push(g_ring, Vec3(cast(double)i, 0.0, 0.0), 0.2, 0.0);
    }
    if (g_ring.count != RING_CAP) return false;
    TrailNode oldest = ring_get(g_ring, 0);
    if (fabs_d(oldest.pos.x - 12.0) > 1e-6) return false;

    checksum = fnv1a64_u64(checksum, cast(ulong)(g_mesh.arc_length * 1000.0));
    checksum = fnv1a64_u64(checksum, cast(ulong)(g_mesh.surface_area * 1000.0));
    return true;
}

ulong benchmark() {
    ulong checksum = 14695981039346656037UL;
    if (!verify_ribbon_kats(checksum)) {
        return 0xDEAD0005UL;
    }

    Vec3 cam = Vec3(1.5, 2.2, -5.0);

    // Scenario A: Sword slash arc over 40 emitter ticks (Bishop-frame ribbon)
    ring_reset(g_ring);
    for (uint step = 0; step < 40; step++) {
        double t = cast(double)step * 0.14;
        Vec3 pos = Vec3(
            1.8 * cos_d(t),
            0.9 * sin_d(2.1 * t) + 0.3 * t * 0.2,
            1.6 * sin_d(t)
        );
        double width = 0.25 + 0.20 * sin_d(t * 0.7);
        ring_push(g_ring, pos, width, t);

        if (step >= 6 && (step % 4) == 0) {
            build_ribbon_strip(g_ring, 3, false, cam, g_mesh);
            checksum = fnv1a64_u64(checksum, cast(ulong)g_mesh.num_tris);
            checksum = fnv1a64_u64(checksum, cast(ulong)(g_mesh.arc_length * 256.0));
            checksum = fnv1a64_u64(checksum, cast(ulong)(g_mesh.surface_area * 256.0));
            for (uint v = 0; v < g_mesh.num_verts; v += 4) {
                checksum = fnv1a64_u64(checksum, quant_vec(g_mesh.verts[v].pos));
                checksum = fnv1a64_u64(checksum, quant_vec(g_mesh.verts[v].normal));
            }
        }
    }

    // Scenario B: Helical wingtip contrail (camera-facing billboard ribbon strip)
    ring_reset(g_ring);
    for (uint step = 0; step < 48; step++) {
        double t = cast(double)step * 0.16;
        Vec3 pos = Vec3(
            0.85 * cos_d(t * 1.3),
            0.85 * sin_d(t * 1.3),
            t * 0.65 - 2.0
        );
        ring_push(g_ring, pos, 0.32, t);

        if (step >= 8 && (step % 5) == 0) {
            build_ribbon_strip(g_ring, 3, true, cam, g_mesh);
            checksum = fnv1a64_u64(checksum, cast(ulong)g_mesh.num_verts);
            checksum = fnv1a64_u64(checksum, cast(ulong)(g_mesh.surface_area * 512.0));
            for (uint v = 0; v < g_mesh.num_verts; v += 4) {
                checksum = fnv1a64_u64(checksum, quant_vec(g_mesh.verts[v].pos));
            }
        }
    }

    return checksum;
}
