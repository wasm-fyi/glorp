#pragma once

#include <stdint.h>
#include <stddef.h>

namespace bsc {

static constexpr uint32_t RC_TOP       = 1u << 24;
static constexpr uint32_t RC_PROB_BITS = 14;
static constexpr uint32_t RC_PROB_TOT  = 1u << RC_PROB_BITS; // 16384

class RangeEncoder {
public:
    RangeEncoder(uint8_t* dst, size_t cap)
        : dst_(dst), cap_(cap), pos_(0), low_(0), range_(0xFFFFFFFFu),
          cache_(0), cache_size_(1), overflow_(false) {}

    void encode_symbol(uint32_t cum_low, uint32_t sym_freq) {
        uint32_t r = range_ >> RC_PROB_BITS;
        low_ += static_cast<uint64_t>(r) * static_cast<uint64_t>(cum_low);
        range_ = r * sym_freq;
        while (range_ < RC_TOP) {
            range_ <<= 8;
            shift_low();
        }
    }

    size_t finish() {
        for (int i = 0; i < 5; i++) {
            shift_low();
        }
        return overflow_ ? 0 : pos_;
    }

    bool overflowed() const { return overflow_; }

private:
    void emit_byte(uint8_t b) {
        if (pos_ < cap_) {
            dst_[pos_++] = b;
        } else {
            overflow_ = true;
        }
    }

    void shift_low() {
        uint32_t low_hi = static_cast<uint32_t>(low_ >> 32);
        if (low_hi != 0 || low_ < 0xFF000000ULL) {
            uint8_t temp = cache_;
            do {
                emit_byte(static_cast<uint8_t>(temp + low_hi));
                temp = 0xFFu;
            } while (--cache_size_ != 0);
            cache_ = static_cast<uint8_t>((low_ >> 24) & 0xFFu);
        }
        cache_size_++;
        low_ = (low_ & 0x00FFFFFFULL) << 8;
    }

    uint8_t* dst_;
    size_t cap_;
    size_t pos_;
    uint64_t low_;
    uint32_t range_;
    uint8_t cache_;
    uint32_t cache_size_;
    bool overflow_;
};

class RangeDecoder {
public:
    RangeDecoder(const uint8_t* src, size_t len)
        : src_(src), len_(len), pos_(0), code_(0), range_(0xFFFFFFFFu) {
        // First byte emitted by encoder is initial dummy cache_ (0x00)
        read_byte();
        for (int i = 0; i < 4; i++) {
            code_ = (code_ << 8) | read_byte();
        }
    }

    uint32_t get_freq_count() const {
        return code_ / (range_ >> RC_PROB_BITS);
    }

    uint32_t decode_symbol(const uint16_t* cum_freq, uint32_t num_syms) {
        uint32_t r = range_ >> RC_PROB_BITS;
        uint32_t target = code_ / r;
        if (target >= RC_PROB_TOT) target = RC_PROB_TOT - 1;

        // Binary search cumulative frequency table
        uint32_t lo = 0;
        uint32_t hi = num_syms;
        while (lo + 1 < hi) {
            uint32_t mid = lo + ((hi - lo) >> 1);
            if (cum_freq[mid] <= target) {
                lo = mid;
            } else {
                hi = mid;
            }
        }
        uint32_t sym = lo;
        uint32_t c_lo = cum_freq[sym];
        uint32_t c_hi = cum_freq[sym + 1];
        code_ -= r * c_lo;
        range_ = r * (c_hi - c_lo);
        while (range_ < RC_TOP) {
            range_ <<= 8;
            code_ = (code_ << 8) | read_byte();
        }
        return sym;
    }

private:
    uint8_t read_byte() {
        return (pos_ < len_) ? src_[pos_++] : 0;
    }

    const uint8_t* src_;
    size_t len_;
    size_t pos_;
    uint32_t code_;
    uint32_t range_;
};

} // namespace bsc
