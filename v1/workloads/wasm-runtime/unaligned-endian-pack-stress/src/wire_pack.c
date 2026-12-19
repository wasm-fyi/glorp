#include "wire_pack.h"
#include <string.h>

static inline uint16_t load_u16(const uint8_t *p) {
    uint16_t v;
    memcpy(&v, p, sizeof(v));
    return v;
}

static inline uint32_t load_u32(const uint8_t *p) {
    uint32_t v;
    memcpy(&v, p, sizeof(v));
    return v;
}

static inline uint64_t load_u64(const uint8_t *p) {
    uint64_t v;
    memcpy(&v, p, sizeof(v));
    return v;
}

static inline void store_u16(uint8_t *p, uint16_t v) {
    memcpy(p, &v, sizeof(v));
}

static inline void store_u32(uint8_t *p, uint32_t v) {
    memcpy(p, &v, sizeof(v));
}

static inline void store_u64(uint8_t *p, uint64_t v) {
    memcpy(p, &v, sizeof(v));
}

static inline uint16_t bswap16(uint16_t x) { return __builtin_bswap16(x); }
static inline uint32_t bswap32(uint32_t x) { return __builtin_bswap32(x); }
static inline uint64_t bswap64(uint64_t x) { return __builtin_bswap64(x); }

static uint32_t record_checksum(uint16_t magic, uint8_t flags, uint32_t seq, uint64_t ts, uint16_t len, uint16_t tag) {
    uint64_t mix = ((uint64_t)magic << 48) ^ ((uint64_t)flags << 40) ^ ((uint64_t)seq << 8) ^ ts;
    mix ^= ((uint64_t)len << 16) | (uint64_t)tag;
    mix *= 0x9E3779B97F4A7C15ULL;
    return (uint32_t)(mix ^ (mix >> 32));
}

void pack_4kb_block(uint8_t *blk, uint32_t base_off, uint32_t block_id, uint32_t *out_count) {
    uint32_t off = base_off;
    uint32_t idx = 0;
    while (off + WIRE_REC_SIZE <= BLOCK_SIZE) {
        uint16_t magic = (uint16_t)(0xA500u | ((block_id + idx) & 0xFFu));
        uint8_t  flags = (uint8_t)((block_id * 17u + idx * 5u) & 0xFFu);
        uint32_t seq   = (block_id << 16) | idx;
        uint64_t ts    = 0x0123456789ABCDEFULL ^ ((uint64_t)seq * 0xBF58476D1CE4E5B9ULL);
        uint16_t len   = (uint16_t)(64u + ((idx * 37u) % 1400u));
        uint16_t tag   = (uint16_t)(0xC000u ^ (idx * 13u));
        uint32_t crc   = record_checksum(magic, flags, seq, ts, len, tag);

        uint8_t *p = blk + off;
        store_u16(p + 0,  bswap16(magic));
        p[2] = flags;
        store_u32(p + 3,  seq);
        store_u64(p + 7,  bswap64(ts));
        store_u16(p + 15, len);
        store_u32(p + 17, bswap32(crc));
        store_u16(p + 21, tag);

        off += WIRE_REC_SIZE;
        idx++;
    }
    *out_count = idx;
}

void transcode_endian_4kb_block(uint8_t *blk, uint32_t base_off, uint32_t count) {
    for (uint32_t i = 0; i < count; i++) {
        uint8_t *p = blk + base_off + i * WIRE_REC_SIZE;
        store_u16(p + 0,  bswap16(load_u16(p + 0)));
        store_u32(p + 3,  bswap32(load_u32(p + 3)));
        store_u64(p + 7,  bswap64(load_u64(p + 7)));
        store_u16(p + 15, bswap16(load_u16(p + 15)));
        store_u32(p + 17, bswap32(load_u32(p + 17)));
        store_u16(p + 21, bswap16(load_u16(p + 21)));
    }
}

uint64_t verify_and_hash_4kb_block(const uint8_t *blk, uint32_t base_off, uint32_t block_id, uint32_t count, int swapped) {
    uint64_t h = 14695981039346656037ULL;
    for (uint32_t i = 0; i < count; i++) {
        const uint8_t *p = blk + base_off + i * WIRE_REC_SIZE;
        uint16_t raw_magic = load_u16(p + 0);
        uint8_t  flags     = p[2];
        uint32_t raw_seq   = load_u32(p + 3);
        uint64_t raw_ts    = load_u64(p + 7);
        uint16_t raw_len   = load_u16(p + 15);
        uint32_t raw_crc   = load_u32(p + 17);
        uint16_t raw_tag   = load_u16(p + 21);

        uint16_t magic = swapped ? raw_magic : bswap16(raw_magic);
        uint32_t seq   = swapped ? bswap32(raw_seq) : raw_seq;
        uint64_t ts    = swapped ? raw_ts : bswap64(raw_ts);
        uint16_t len   = swapped ? bswap16(raw_len) : raw_len;
        uint32_t crc   = swapped ? raw_crc : bswap32(raw_crc);
        uint16_t tag   = swapped ? bswap16(raw_tag) : raw_tag;

        if (seq != ((block_id << 16) | i)) return 0xDEAD0001ULL;
        if (crc != record_checksum(magic, flags, seq, ts, len, tag)) return 0xDEAD0002ULL;

        h ^= ts ^ ((uint64_t)crc << 32) ^ ((uint64_t)magic << 16) ^ (uint64_t)tag;
        h *= 1099511628211ULL;
    }
    return h;
}
