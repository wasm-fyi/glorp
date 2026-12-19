#include "chunk.h"
#include "glorp_shim.h"

void generate_isometric_world(VoxelChunk *c) {
    for (int i = 0; i < CVOL; i++) {
        c->blocks[i] = BLK_AIR;
        c->light[i] = 0;
    }
    c->add_head = c->add_tail = 0;
    c->rem_head = c->rem_tail = 0;

    /* Undulating terrain heightfield + subterranean cavern + temple arches */
    for (int z = 0; z < CZ; z++) {
        for (int x = 0; x < CX; x++) {
            int dx = x - 16;
            int dz = z - 16;
            int h = 10 + ((x * 3 + z * 5) % 4) - (dx * dx + dz * dz) / 48;
            if (h < 5) h = 5;
            if (h > 18) h = 18;
            for (int y = 0; y <= h; y++) {
                c->blocks[voxel_idx(x, y, z)] = BLK_STONE;
            }
            /* Pond in SE corner */
            if (x >= 20 && x <= 28 && z >= 20 && z <= 28) {
                for (int y = h + 1; y <= 10; y++) {
                    c->blocks[voxel_idx(x, y, z)] = BLK_WATER;
                }
            }
        }
    }

    /* Carve underground vault room (y = 3..9, x = 6..24, z = 6..22) */
    for (int y = 3; y <= 9; y++) {
        for (int z = 6; z <= 22; z++) {
            for (int x = 6; x <= 24; x++) {
                c->blocks[voxel_idx(x, y, z)] = BLK_AIR;
            }
        }
    }

    /* Stone pillars & stained glass cathedral roof over central hall */
    for (int y = 10; y <= 20; y++) {
        c->blocks[voxel_idx(10, y, 10)] = BLK_STONE;
        c->blocks[voxel_idx(20, y, 10)] = BLK_STONE;
        c->blocks[voxel_idx(10, y, 18)] = BLK_STONE;
        c->blocks[voxel_idx(20, y, 18)] = BLK_STONE;
    }
    for (int z = 10; z <= 18; z++) {
        for (int x = 10; x <= 20; x++) {
            c->blocks[voxel_idx(x, 21, z)] = (x < 15) ? BLK_GLASS_RED : BLK_GLASS_BLUE;
        }
    }

    /* Canopy tree with leaves blocking partial skylight */
    for (int y = 12; y <= 19; y++) {
        c->blocks[voxel_idx(6, y, 25)] = BLK_STONE;
    }
    for (int dy = -2; dy <= 2; dy++) {
        for (int dz = -2; dz <= 2; dz++) {
            for (int dx = -2; dx <= 2; dx++) {
                if (dx * dx + dy * dy + dz * dz <= 6) {
                    int px = 6 + dx, py = 20 + dy, pz = 25 + dz;
                    if (px >= 0 && px < CX && py >= 0 && py < CY && pz >= 0 && pz < CZ) {
                        c->blocks[voxel_idx(px, py, pz)] = BLK_LEAVES;
                    }
                }
            }
        }
    }

    /* Place initial RGB emitters in vault & courtyard */
    c->blocks[voxel_idx(8, 5, 8)]   = BLK_TORCH_WARM;
    c->blocks[voxel_idx(22, 5, 8)]  = BLK_CRYSTAL_ARC;
    c->blocks[voxel_idx(15, 4, 14)] = BLK_BRAZIER_GRN;
    c->blocks[voxel_idx(8, 6, 20)]  = BLK_TORCH_WARM;
    c->blocks[voxel_idx(22, 6, 20)] = BLK_CRYSTAL_ARC;
    c->blocks[voxel_idx(15, 14, 14)] = BLK_TORCH_WARM;
}
