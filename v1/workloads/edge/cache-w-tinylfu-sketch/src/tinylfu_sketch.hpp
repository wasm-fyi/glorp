#pragma once

#include <stdint.h>

namespace wtiny {

class TinyLfuSketch {
public:
    static constexpr uint32_t kRows = 4;

    bool init(uint32_t capacity);
    void clear();

    void increment(uint64_t key);
    uint32_t estimate(uint64_t key) const;

    uint32_t reset_count() const { return reset_count_; }
    uint32_t sample_size() const { return sample_size_; }
    uint32_t width() const { return width_; }
    uint64_t doorkeeper_hits() const { return doorkeeper_hits_; }

private:
    void reset_counters();
    uint32_t get_nibble(uint32_t row, uint32_t col) const;
    bool inc_nibble(uint32_t row, uint32_t col);

    uint8_t* table_ = nullptr;      // kRows * (width_ / 2) bytes (4-bit packed nibbles)
    uint64_t* doorkeeper_ = nullptr; // bitset of dk_words_ * 64 bits
    uint32_t width_ = 0;            // power of 2
    uint32_t width_mask_ = 0;
    uint32_t row_bytes_ = 0;
    uint32_t dk_bits_mask_ = 0;
    uint32_t dk_words_ = 0;
    uint32_t sample_size_ = 0;
    uint32_t reset_threshold_ = 0;
    uint32_t reset_count_ = 0;
    uint64_t doorkeeper_hits_ = 0;
};

} // namespace wtiny
