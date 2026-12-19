#include "chunk.h"
#include "glorp_shim.h"

uint64_t benchmark(void) {
    glorp_heap_reset();
    VoxelChunk *chunk = (VoxelChunk *)glorp_malloc(sizeof(VoxelChunk));

    generate_isometric_world(chunk);
    light_seed_skylight(chunk);
    light_seed_emitters(chunk);

    uint64_t digest = glorp_fnv1a64_init();
    digest = glorp_fnv1a64_u64(digest, composite_isometric_and_hash(chunk, 0.90f, 0.95f, 1.00f));

    /* Dynamic lighting mutations: extinguish torches, breach cathedral roof, place new crystal */
    light_remove_block_and_relight(chunk, 8, 5, 8, BLK_AIR);
    light_remove_block_and_relight(chunk, 22, 5, 8, BLK_AIR);
    light_remove_block_and_relight(chunk, 15, 21, 14, BLK_AIR);
    light_remove_block_and_relight(chunk, 14, 21, 14, BLK_AIR);
    light_remove_block_and_relight(chunk, 15, 21, 15, BLK_AIR);
    light_seed_skylight(chunk);
    digest = glorp_fnv1a64_u64(digest, composite_isometric_and_hash(chunk, 0.72f, 0.80f, 0.96f));

    /* Place pillar blocking torch light & insert green brazier + warm torch */
    light_remove_block_and_relight(chunk, 15, 4, 14, BLK_STONE);
    light_place_emitter(chunk, 12, 5, 16, BLK_CRYSTAL_ARC);
    light_place_emitter(chunk, 19, 6, 12, BLK_TORCH_WARM);
    light_place_emitter(chunk, 24, 11, 24, BLK_BRAZIER_GRN);
    digest = glorp_fnv1a64_u64(digest, composite_isometric_and_hash(chunk, 0.35f, 0.42f, 0.68f));

    return digest;
}
