module voxel_scene;

import math_pure;

@nogc nothrow:

// 1024^3 = 1,073,741,824 (1.07 billion) voxel domain -> depth 10 octree!
// Level 0 = 1024^3 root, ..., Level 8 = 4^3, Level 9 = 2^3, Level 10 = 1^3 leaf.
enum uint VOXEL_DIM = 1024u;
enum uint MAX_DEPTH = 10u;

enum ubyte MAT_EMPTY = 0;
enum ubyte MAT_STONE = 1;
enum ubyte MAT_GOLD  = 2;
enum ubyte MAT_MOSS  = 3;
enum ubyte MAT_BASALT = 4;
enum ubyte MAT_GLOW  = 5;

// Evaluate SDF / constructive solid geometry for an arbitrary subcube [x0..x0+size)^3.
// Returns:
//   -1 if mixed (must subdivide),
//    0 if guaranteed completely empty,
//   >0 material ID if guaranteed completely solid & uniform.
int classifyBox(int x0, int y0, int z0, int size) {
    // Quick vertical slab bounds for entire 1024^3 domain:
    // Ground height never exceeds y=260, towers/arches/spheres reach y=896.
    if (y0 >= 900) return MAT_EMPTY;

    float hs = 0.5f * cast(float)size;
    float cx = cast(float)x0 + hs;
    float cy = cast(float)y0 + hs;
    float cz = cast(float)z0 + hs;
    // Bounding sphere radius of box
    float boxR = hs * 1.7320508f;

    // 1) Repeating modular voxel colonnade & arch grid (period = 256 -> yields massive SVDAG subtree sharing!)
    // Tile local coordinates into [0, 256)
    int tx = x0 & 255;
    int tz = z0 & 255;
    if (size <= 256) {
        float lcx = cast(float)tx + hs;
        float lcz = cast(float)tz + hs;

        // Corner pillar at (48..80, 0..512, 48..80) and symmetric at (176..208)
        // Check if box is completely inside or outside repeating 256x256 modular temple cell
        if (size <= 32 && y0 >= 64 && y0 + size <= 512) {
            bool inPillarX = (tx >= 48 && tx + size <= 80) || (tx >= 176 && tx + size <= 208);
            bool inPillarZ = (tz >= 48 && tz + size <= 80) || (tz >= 176 && tz + size <= 208);
            if (inPillarX && inPillarZ) {
                return ((y0 >> 5) & 1) == 0 ? MAT_STONE : MAT_GOLD;
            }
        }
        // Central repeating sphere inside each 256^3 module at (128, 320, 128), R=44
        float dx = lcx - 128.0f;
        float dy = cy - 320.0f;
        float dz = lcz - 128.0f;
        float dSphere = sqrtF(dx * dx + dy * dy + dz * dz) - 44.0f;
        if (dSphere < -boxR) return MAT_GOLD;
        // Arch ring in each 256^3 module: torus-like span at y=512..576
        if (y0 >= 512 && y0 + size <= 576 && size <= 32) {
            bool archBridgeX = (tz >= 52 && tz + size <= 76) || (tz >= 180 && tz + size <= 204);
            bool archBridgeZ = (tx >= 52 && tx + size <= 76) || (tx >= 180 && tx + size <= 204);
            if (archBridgeX || archBridgeZ) {
                // Carve circular arch openings along span
                float ax = lcx - 128.0f;
                float ay = cy - 512.0f;
                float az = lcz - 128.0f;
                float dHoleX = sqrtF(ax * ax + ay * ay) - 38.0f;
                float dHoleZ = sqrtF(az * az + ay * ay) - 38.0f;
                if (dHoleX > boxR && dHoleZ > boxR) return MAT_STONE;
            }
        }
    }

    // 2) Rolling sinusoidal + terraced terrain base (y < 96)
    if (y0 + size <= 48) {
        return MAT_BASALT;
    }

    // For leaf level (size == 1), evaluate exact voxel
    if (size == 1) {
        return evalVoxel(x0, y0, z0);
    }

    // Coarse empty rejection when box is strictly above all geometry
    // Check max possible height in this box:
    if (y0 > 620) {
        // Only central floating octahedron + Menger core in [384..640, 620..880, 384..640]
        if (x0 + size <= 384 || x0 >= 640 || z0 + size <= 384 || z0 >= 640 || y0 >= 880) {
            return MAT_EMPTY;
        }
    }

    // If box is in empty sky band above terrain and away from pillars/spheres/arches:
    if (y0 >= 120 && y0 + size <= 260 && size <= 64) {
        // Only pillars occupy (48..80) and (176..208) mod 256
        int tx0 = x0 & 255;
        int tz0 = z0 & 255;
        bool missX = (tx0 + size <= 48) || (tx0 >= 80 && tx0 + size <= 176) || (tx0 >= 208);
        bool missZ = (tz0 + size <= 48) || (tz0 >= 80 && tz0 + size <= 176) || (tz0 >= 208);
        bool missCore = (x0 + size <= 384 || x0 >= 640 || z0 + size <= 384 || z0 >= 640);
        if ((missX || missZ) && missCore) return MAT_EMPTY;
    }

    return -1;
}

ubyte evalVoxel(int x, int y, int z) {
    // 1. Periodic terrain floor with terraced basalt/moss
    float fx = cast(float)x * 0.018f;
    float fz = cast(float)z * 0.018f;
    float h = 56.0f + 18.0f * sinF(fx) * cosF(fz) + 8.0f * sinF(fx * 2.7f + fz * 1.9f);
    int ih = cast(int)h;
    if (y <= ih) {
        if (y >= ih - 2) return ((x ^ z) & 7) == 0 ? MAT_STONE : MAT_MOSS;
        return MAT_BASALT;
    }

    // 2. Repeating 256^3 colonnade modules (yields identical 256^3 / 128^3 / 64^3 subtrees -> high SVDAG dedup!)
    int lx = x & 255;
    int lz = z & 255;

    // Fluted pillars
    bool px = (lx >= 48 && lx < 80) || (lx >= 176 && lx < 208);
    bool pz = (lz >= 48 && lz < 80) || (lz >= 176 && lz < 208);
    if (px && pz && y < 512) {
        // Fluting grooves
        int cx = (lx < 128) ? (lx - 64) : (lx - 192);
        int cz = (lz < 128) ? (lz - 64) : (lz - 192);
        int r2 = cx * cx + cz * cz;
        if (r2 <= 210) {
            if ((y & 63) < 6) return MAT_GOLD;
            return MAT_STONE;
        }
    }

    // Upper colonnade entablature with arches at y in [512, 576)
    if (y >= 512 && y < 576) {
        bool bx = (lz >= 50 && lz < 78) || (lz >= 178 && lz < 206);
        bool bz = (lx >= 50 && lx < 78) || (lx >= 178 && lx < 206);
        if (bx || bz) {
            int dx = lx - 128;
            int dy = y - 512;
            int dz = lz - 128;
            if (dx * dx + dy * dy >= 1369 && dz * dz + dy * dy >= 1369) {
                return (y >= 564) ? MAT_GOLD : MAT_STONE;
            }
        }
    }

    // Floating energy orb per 256-cell
    {
        int dx = lx - 128;
        int dy = y - 320;
        int dz = lz - 128;
        int d2 = dx * dx + dy * dy + dz * dz;
        if (d2 <= 1936) {
            return (d2 >= 1500 && ((lx + y + lz) & 3) == 0) ? MAT_GLOW : MAT_GOLD;
        }
    }

    // 3. Central Menger-sponge monument in [384..640, 580..836, 384..640]
    if (x >= 384 && x < 640 && y >= 580 && y < 836 && z >= 384 && z < 640) {
        int mx = x - 384;
        int my = y - 580;
        int mz = z - 384;
        bool solid = true;
        int scale = 256;
        for (int iter = 0; iter < 4; iter++) {
            int sub = scale / 3;
            if (sub < 1) break;
            int cx = (mx % scale) / sub;
            int cy = (my % scale) / sub;
            int cz = (mz % scale) / sub;
            int mid = (cx == 1 ? 1 : 0) + (cy == 1 ? 1 : 0) + (cz == 1 ? 1 : 0);
            if (mid >= 2) {
                solid = false;
                break;
            }
            scale = sub;
        }
        if (solid) {
            return ((mx ^ my ^ mz) & 15) == 0 ? MAT_GLOW : MAT_STONE;
        }
    }

    return MAT_EMPTY;
}
