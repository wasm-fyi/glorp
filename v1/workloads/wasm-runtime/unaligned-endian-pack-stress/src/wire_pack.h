#ifndef WIRE_PACK_H
#define WIRE_PACK_H

#include <stdint.h>

#define BLOCK_SIZE 4096u
#define WIRE_REC_SIZE 23u

typedef struct __attribute__((packed)) {
    uint16_t magic_be;
    uint8_t  flags;
    uint32_t seq_le;
    uint64_t ts_be;
    uint16_t len_le;
    uint32_t crc_be;
    uint16_t tag_le;
} PackedWireRecord;

void pack_4kb_block(uint8_t *blk, uint32_t base_off, uint32_t block_id, uint32_t *out_count);
void transcode_endian_4kb_block(uint8_t *blk, uint32_t base_off, uint32_t count);
uint64_t verify_and_hash_4kb_block(const uint8_t *blk, uint32_t base_off, uint32_t block_id, uint32_t count, int swapped);

#endif
