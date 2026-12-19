module heightmap;

import mem;

const int GRID_N = 128;
const int MIP_LEVELS = 8; // 128, 64, 32, 16, 8, 4, 2, 1
const int VOX_W = 64;
const int VOX_H = 32;
const int VOX_D = 64;

struct TerrainWorld {
    float[GRID_N * GRID_N] h0;      // Level 0: 128x128
    float[64 * 64] h1;
    float[32 * 32] h2;
    float[16 * 16] h3;
    float[8 * 8] h4;
    float[4 * 4] h5;
    float[2 * 2] h6;
    float[1] h7;                    // Root 1x1
    char[VOX_W * VOX_H * VOX_D] voxels;
}

fn float* mip_ptr(TerrainWorld* w, int level, int* dim_out) {
    switch (level) {
        case 0: *dim_out = 128; return &w.h0[0];
        case 1: *dim_out = 64;  return &w.h1[0];
        case 2: *dim_out = 32;  return &w.h2[0];
        case 3: *dim_out = 16;  return &w.h3[0];
        case 4: *dim_out = 8;   return &w.h4[0];
        case 5: *dim_out = 4;   return &w.h5[0];
        case 6: *dim_out = 2;   return &w.h6[0];
        default: *dim_out = 1;  return &w.h7[0];
    }
}

fn float get_mip(TerrainWorld* w, int level, int x, int z) {
    int dim = 0;
    float* p = mip_ptr(w, level, &dim);
    return p[z * dim + x];
}

fn void terrain_init(TerrainWorld* w) {
    // Synthesize procedural terrain heightfield with mountain ridges, crater rim, canyon, and voxel towers
    for (int z = 0; z < GRID_N; z++) {
        for (int x = 0; x < GRID_N; x++) {
            double fx = (double)x / (double)GRID_N;
            double fz = (double)z / (double)GRID_N;

            double ridge = 14.0 * mem::m_fabs(mem::m_sin(fx * 9.0 + 0.4 * mem::m_cos(fz * 7.0)));
            double hills = 6.5 * mem::m_sin(fx * 15.0 + 0.7) * mem::m_cos(fz * 13.0 - 0.3);
            double dx = (double)x - 64.0;
            double dz = (double)z - 64.0;
            double dist = mem::m_sqrt(dx * dx + dz * dz);
            double crater = 10.0 * mem::m_cos((dist - 26.0) * 0.14);
            if (dist > 44.0) crater = 0.0;

            double h = 4.0 + ridge + hills + crater;
            // Steep canyon notch along x near 88
            if (x >= 84 && x <= 92 && z > 18 && z < 110) {
                h *= 0.22;
            }
            // Voxel monolith towers
            if ((x >= 28 && x <= 32 && z >= 28 && z <= 32) ||
                (x >= 96 && x <= 99 && z >= 88 && z <= 91)) {
                h += 12.0;
            }
            if (h < 0.5) h = 0.5;
            w.h0[z * GRID_N + x] = (float)h;
        }
    }

    // Build quadtree max-mipmap bottom-up
    for (int lvl = 1; lvl < MIP_LEVELS; lvl++) {
        int cdim = 0;
        int pdim = 0;
        float* child = mip_ptr(w, lvl - 1, &cdim);
        float* parent = mip_ptr(w, lvl, &pdim);
        for (int z = 0; z < pdim; z++) {
            for (int x = 0; x < pdim; x++) {
                int cx = x * 2;
                int cz = z * 2;
                float a = child[cz * cdim + cx];
                float b = child[cz * cdim + (cx + 1)];
                float c = child[(cz + 1) * cdim + cx];
                float d = child[(cz + 1) * cdim + (cx + 1)];
                parent[z * pdim + x] = mem::m_maxf(mem::m_maxf(a, b), mem::m_maxf(c, d));
            }
        }
    }

    // Populate 64x32x64 3D voxel world with terrain floor + stone arch bridges + cave overhang
    for (int z = 0; z < VOX_D; z++) {
        for (int x = 0; x < VOX_W; x++) {
            float th = w.h0[(z * 2) * GRID_N + (x * 2)] * 0.75f;
            int h_vox = (int)th;
            if (h_vox > VOX_H - 4) h_vox = VOX_H - 4;
            for (int y = 0; y < VOX_H; y++) {
                char occ = (y <= h_vox) ? 1 : 0;
                // Carve an arch tunnel along x = 32..36, z = 12..52
                if (x >= 28 && x <= 36 && z >= 12 && z <= 52 && y >= 5 && y <= 11) {
                    occ = 0;
                }
                // Floating voxel bridge at y = 20..22
                if (x >= 16 && x <= 48 && z >= 29 && z <= 34 && y >= 20 && y <= 22) {
                    occ = 2;
                }
                w.voxels[(y * VOX_D + z) * VOX_W + x] = occ;
            }
        }
    }
}
