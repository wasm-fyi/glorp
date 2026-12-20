module main;

import mem;
import heightmap;
import dda;

TerrainWorld g_world;

fn ulong mix64(ulong h, ulong x) @inline {
    h ^= x;
    h *= 1099511628211;
    h ^= (h >> 33);
    h *= 0xff51afd7ed558ccd;
    return h ^ (h >> 33);
}

fn ulong splitmix64(ulong* s) @inline {
    *s += 0x9e3779b97f4a7c15;
    ulong z = *s;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn float rand_range(ulong* s, float lo, float hi) @inline {
    float u = (float)(splitmix64(s) >> 40) * (1.0f / 16777216.0f);
    return lo + (hi - lo) * u;
}

fn uint benchmark() @export("benchmark") {
    heightmap::terrain_init(&g_world);

    ulong rng = 0x4B1D55AA12345678;
    ulong checksum = 14695981039346656037;
    ulong flat_steps_total = 0;
    ulong mip_steps_total = 0;

    // 1. Trace 192 validation rays comparing flat DDA vs quadtree max-mipmap DDA bit-for-bit
    for (int i = 0; i < 192; i++) {
        float ox = rand_range(&rng, 4.0f, 124.0f);
        float oz = rand_range(&rng, 4.0f, 124.0f);
        float oy = rand_range(&rng, 22.0f, 44.0f);
        double ang = (double)rand_range(&rng, 0.0f, 6.283185f);
        float pitch = rand_range(&rng, -0.45f, -0.04f);
        float ch = (float)mem::m_sqrt((double)(1.0f - pitch * pitch));
        float dx = ch * (float)mem::m_cos(ang);
        float dy = pitch;
        float dz = ch * (float)mem::m_sin(ang);

        RayHit hf = dda::dda_heightmap_flat(&g_world, ox, oy, oz, dx, dy, dz, 220.0f);
        RayHit hm = dda::dda_heightmap_mipmap(&g_world, ox, oy, oz, dx, dy, dz, 220.0f);

        if (hf.hit != hm.hit) return 0xDEAD0005;
        if (hf.hit) {
            if (hf.cell_x != hm.cell_x || hf.cell_z != hm.cell_z) return 0xDEAD0006;
            if (mem::m_fabsf(hf.t_hit - hm.t_hit) > 1e-2f) return 0xDEAD0007;
        }
        flat_steps_total += hf.steps;
        mip_steps_total += hm.steps;

        checksum = mix64(checksum, (ulong)(hm.hit ? 1 : 0));
        checksum = mix64(checksum, (ulong)((long)hm.cell_x * 131 + (long)hm.cell_z));
        checksum = mix64(checksum, (ulong)(long)(hm.t_hit * 1024.0f));
    }

    // Mipmap DDA must achieve substantial step savings over flat DDA
    if (mip_steps_total >= flat_steps_total) return 0xDEAD0008;

    // 2. Trace 768 high-altitude sightline & terrain-following rays using max-mipmap DDA
    for (int i = 0; i < 768; i++) {
        float ox = rand_range(&rng, 2.0f, 126.0f);
        float oz = rand_range(&rng, 2.0f, 126.0f);
        float oy = rand_range(&rng, 18.0f, 52.0f);
        double ang = (double)rand_range(&rng, 0.0f, 6.283185f);
        float dy = rand_range(&rng, -0.60f, 0.05f);
        float ch = (float)mem::m_sqrt((double)(1.0f - dy * dy));
        float dx = ch * (float)mem::m_cos(ang);
        float dz = ch * (float)mem::m_sin(ang);

        RayHit hm = dda::dda_heightmap_mipmap(&g_world, ox, oy, oz, dx, dy, dz, 200.0f);
        checksum = mix64(checksum, (ulong)hm.steps);
        if (hm.hit) {
            checksum = mix64(checksum, (ulong)(hm.cell_x << 16 | hm.cell_z << 4 | hm.normal_axis));
            checksum = mix64(checksum, (ulong)(long)(hm.t_hit * 512.0f));
        }
    }

    // 3. Trace 512 3D voxel rays through cave arches and floating voxel bridges
    for (int i = 0; i < 512; i++) {
        float ox = rand_range(&rng, 6.0f, 58.0f);
        float oz = rand_range(&rng, 6.0f, 58.0f);
        float oy = rand_range(&rng, 8.0f, 28.0f);
        double ang = (double)rand_range(&rng, 0.0f, 6.283185f);
        float dy = rand_range(&rng, -0.45f, 0.25f);
        float ch = (float)mem::m_sqrt((double)(1.0f - dy * dy));
        float dx = ch * (float)mem::m_cos(ang);
        float dz = ch * (float)mem::m_sin(ang);

        RayHit hv = dda::dda_voxel_3d(&g_world, ox, oy, oz, dx, dy, dz, 96.0f);
        checksum = mix64(checksum, (ulong)hv.steps);
        if (hv.hit) {
            checksum = mix64(checksum, (ulong)((hv.cell_x << 16) | (hv.cell_y << 8) | hv.cell_z));
            checksum = mix64(checksum, (ulong)(long)(hv.t_hit * 512.0f));
        }
    }

    return (uint)(checksum ^ (checksum >> 32));
}
