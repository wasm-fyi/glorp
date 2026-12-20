#ifndef MORTON_HPP
#define MORTON_HPP

#include "glorp_shim.h"

void *operator new(size_t s);
void *operator new[](size_t s);
void operator delete(void *p) noexcept;
void operator delete[](void *p) noexcept;
void operator delete(void *p, size_t) noexcept;
void operator delete[](void *p, size_t) noexcept;

struct alignas(16) MortonBlock {
    uint8_t  fca[8];   // 16 x 4-bit Fullness Counters
    uint32_t ota;      // 16-bit Overflow Tracking Array + overflow flags
    uint32_t total_fp; // cached count of fingerprints stored in fsa (0..48)
    uint8_t  fsa[48];  // 48 x 8-bit compressed fingerprints (3 x v128_t)
};
static_assert(sizeof(MortonBlock) == 64, "MortonBlock must be exactly 512 bits (64 bytes)");

struct OverflowEntry {
    uint32_t bucket;
    uint8_t  fp;
};

struct MortonStats {
    uint32_t inserted_primary;
    uint32_t inserted_secondary;
    uint32_t cuckoo_kicks;
    uint32_t overflow_count;
    uint32_t ota_short_circuits;
};

class MortonFilter {
public:
    explicit MortonFilter(uint32_t num_blocks);
    ~MortonFilter();

    bool insert(uint64_t key);
    bool contains(uint64_t key, bool &ota_short_circuited) const;
    bool remove(uint64_t key);

    uint32_t num_blocks() const { return num_blocks_; }
    uint32_t total_buckets() const { return num_buckets_; }
    uint32_t overflow_size() const { return overflow_len_; }
    const MortonStats &stats() const { return stats_; }
    const MortonBlock *blocks() const { return blocks_; }

private:
    uint32_t num_blocks_;
    uint32_t num_buckets_;
    uint32_t bucket_mask_;
    MortonBlock *blocks_;
    OverflowEntry *overflow_;
    uint32_t overflow_len_;
    uint32_t overflow_cap_;
    mutable MortonStats stats_;
    uint32_t rng_state_;

    static inline uint8_t get_fca(const MortonBlock &blk, uint32_t lb) {
        uint8_t byte = blk.fca[lb >> 1];
        return (lb & 1u) ? (byte >> 4) : (byte & 0x0Fu);
    }
    static inline void set_fca(MortonBlock &blk, uint32_t lb, uint8_t val) {
        uint8_t &byte = blk.fca[lb >> 1];
        if (lb & 1u) {
            byte = (uint8_t)((byte & 0x0Fu) | ((val & 0x0Fu) << 4));
        } else {
            byte = (uint8_t)((byte & 0xF0u) | (val & 0x0Fu));
        }
    }

    void hash_key(uint64_t key, uint32_t &b1, uint8_t &fp) const;
    uint32_t alt_bucket(uint32_t b, uint8_t fp) const;
    uint32_t fca_offset(const MortonBlock &blk, uint32_t lb) const;
    bool simd_block_contains(const MortonBlock &blk, uint32_t off, uint32_t len, uint8_t fp) const;
    bool block_append(uint32_t bucket, uint8_t fp);
    bool block_erase(uint32_t bucket, uint8_t fp);
    void push_overflow(uint32_t bucket, uint8_t fp);
    bool overflow_contains(uint32_t bucket, uint8_t fp) const;
    bool overflow_erase(uint32_t bucket, uint8_t fp);
};

#endif
