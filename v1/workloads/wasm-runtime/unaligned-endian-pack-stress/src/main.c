#include "glorp_shim.h"
#include "wire_pack.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint8_t *block = (uint8_t *)glorp_malloc(BLOCK_SIZE);
    uint64_t h = 14695981039346656037ULL;

    // Exercise all 8 byte alignments across 16 x 4KB packed blocks
    for (uint32_t blk_id = 0; blk_id < 16u; blk_id++) {
        uint32_t base_off = blk_id & 7u;
        for (uint32_t i = 0; i < BLOCK_SIZE; i++) {
            block[i] = (uint8_t)(i ^ blk_id);
        }

        uint32_t count = 0;
        pack_4kb_block(block, base_off, blk_id, &count);
        if (count < 170u) return 0xDEAD0100ULL;

        uint64_t h1 = verify_and_hash_4kb_block(block, base_off, blk_id, count, 0);
        if ((h1 >> 16) == 0xDEADULL) return h1;

        // Flip every unaligned multi-byte field in-place across the 4KB block
        transcode_endian_4kb_block(block, base_off, count);
        uint64_t h2 = verify_and_hash_4kb_block(block, base_off, blk_id, count, 1);
        if (h2 != h1) return 0xDEAD0200ULL;

        // Flip back and verify round-trip invariance
        transcode_endian_4kb_block(block, base_off, count);
        uint64_t h3 = verify_and_hash_4kb_block(block, base_off, blk_id, count, 0);
        if (h3 != h1) return 0xDEAD0300ULL;

        h ^= h1 ^ ((uint64_t)count << 40);
        h *= 1099511628211ULL;
    }

    return h;
}
