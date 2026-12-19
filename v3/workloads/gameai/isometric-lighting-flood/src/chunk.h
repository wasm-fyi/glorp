#ifndef CHUNK_H
#define CHUNK_H

#include <stdint.h>
#include <stddef.h>

#define CX 32
#define CY 32
#define CZ 32
#define CVOL (CX * CY * CZ)

enum BlockKind {
    BLK_AIR         = 0,
    BLK_STONE       = 1,
    BLK_LEAVES      = 2,
    BLK_WATER       = 3,
    BLK_GLASS_RED   = 4,
    BLK_GLASS_BLUE  = 5,
    BLK_TORCH_WARM  = 6,
    BLK_CRYSTAL_ARC = 7,
    BLK_BRAZIER_GRN = 8
};

/* Light nibble layout inside uint16_t:
 *   bits  0..3 : Red   (0..15)
 *   bits  4..7 : Green (0..15)
 *   bits  8..11: Blue  (0..15)
 *   bits 12..15: Sky   (0..15)
 */
static inline int voxel_idx(int x, int y, int z) {
    return (y << 10) | (z << 5) | x;
}

static inline uint8_t get_nibble(uint16_t packed, int ch) {
    return (uint8_t)((packed >> (ch * 4)) & 0xFu);
}

static inline uint16_t set_nibble(uint16_t packed, int ch, uint8_t val) {
    uint16_t mask = (uint16_t)(0xFu << (ch * 4));
    return (uint16_t)((packed & ~mask) | (((uint16_t)(val & 0xFu)) << (ch * 4)));
}

typedef struct {
    int32_t idx;
    uint8_t val;
} LightNode;

typedef struct {
    uint8_t blocks[CVOL];
    uint16_t light[CVOL]; /* 4-bit R, G, B, Sky */
    LightNode add_q[CVOL * 2];
    LightNode rem_q[CVOL * 2];
    int32_t add_head, add_tail;
    int32_t rem_head, rem_tail;
} VoxelChunk;

void generate_isometric_world(VoxelChunk *c);
void mutate_world_step(VoxelChunk *c, int step);

void light_seed_skylight(VoxelChunk *c);
void light_seed_emitters(VoxelChunk *c);
void light_solve_channel(VoxelChunk *c, int ch);
void light_remove_block_and_relight(VoxelChunk *c, int x, int y, int z, uint8_t new_blk);
void light_place_emitter(VoxelChunk *c, int x, int y, int z, uint8_t emitter_blk);

uint64_t composite_isometric_and_hash(const VoxelChunk *c, float sky_tint_r, float sky_tint_g, float sky_tint_b);

#endif
