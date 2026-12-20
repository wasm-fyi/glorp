#ifndef GLORP_G711_HPP
#define GLORP_G711_HPP

#include <stdint.h>
#include <stddef.h>
#include <math.h>

namespace g711 {

inline constexpr uint16_t ULAW_BIAS = 0x84u; /* 132 */
inline constexpr int32_t  ULAW_CLIP = 32635;
inline constexpr int32_t  ALAW_CLIP = 32635;

/* 128-entry segment lookup table for fast 7-bit magnitude -> chord index */
inline constexpr uint8_t make_seg_lut_entry(uint8_t idx) {
    if (idx & 0x80u) return 7u;
    if (idx & 0x40u) return 6u;
    if (idx & 0x20u) return 5u;
    if (idx & 0x10u) return 4u;
    if (idx & 0x08u) return 3u;
    if (idx & 0x04u) return 2u;
    if (idx & 0x02u) return 1u;
    return 0u;
}

struct Tables {
    int16_t ulaw_decode[256];
    int16_t alaw_decode[256];
    uint8_t ulaw_to_alaw[256];
    uint8_t alaw_to_ulaw[256];
    uint8_t seg_end_lut[256];

    constexpr Tables() : ulaw_decode{}, alaw_decode{}, ulaw_to_alaw{}, alaw_to_ulaw{}, seg_end_lut{} {
        for (int i = 0; i < 256; ++i) {
            seg_end_lut[i] = make_seg_lut_entry(static_cast<uint8_t>(i));
        }

        /* ITU-T G.711 mu-law 256-entry decode table */
        for (int i = 0; i < 256; ++i) {
            uint8_t uval = static_cast<uint8_t>(~i);
            int32_t t = ((static_cast<int32_t>(uval & 0x0Fu) << 3) + ULAW_BIAS) << ((uval & 0x70u) >> 4);
            t -= ULAW_BIAS;
            ulaw_decode[i] = static_cast<int16_t>((uval & 0x80u) ? -t : t);
        }

        /* ITU-T G.711 A-law 256-entry decode table */
        for (int i = 0; i < 256; ++i) {
            uint8_t aval = static_cast<uint8_t>(i ^ 0x55u);
            int32_t t = static_cast<int32_t>(aval & 0x0Fu) << 4;
            int32_t seg = static_cast<int32_t>((aval & 0x70u) >> 4);
            if (seg == 0) {
                t += 8;
            } else if (seg == 1) {
                t += 0x108;
            } else {
                t += 0x108;
                t <<= (seg - 1);
            }
            alaw_decode[i] = static_cast<int16_t>((aval & 0x80u) ? t : -t);
        }
    }
};

inline constexpr Tables kBaseTables{};

/* Encode one 16-bit signed linear PCM sample to 8-bit ITU-T G.711 mu-law */
inline uint8_t encode_ulaw(int16_t pcm) {
    int32_t sample = static_cast<int32_t>(pcm);
    uint8_t sign = 0x00u;
    if (sample < 0) {
        sample = -sample;
        sign = 0x80u;
    }
    if (sample > ULAW_CLIP) {
        sample = ULAW_CLIP;
    }
    sample += ULAW_BIAS;

    uint8_t seg = 0;
    if (sample >= 0x4000) seg = 7;
    else if (sample >= 0x2000) seg = 6;
    else if (sample >= 0x1000) seg = 5;
    else if (sample >= 0x0800) seg = 4;
    else if (sample >= 0x0400) seg = 3;
    else if (sample >= 0x0200) seg = 2;
    else if (sample >= 0x0100) seg = 1;
    else seg = 0;

    uint8_t mantissa = static_cast<uint8_t>((sample >> (seg + 3)) & 0x0Fu);
    uint8_t uval = static_cast<uint8_t>(sign | (seg << 4) | mantissa);
    return static_cast<uint8_t>(~uval);
}

/* Encode one 16-bit signed linear PCM sample to 8-bit ITU-T G.711 A-law */
inline uint8_t encode_alaw(int16_t pcm) {
    int32_t sample = static_cast<int32_t>(pcm);
    uint8_t mask = 0xD5u; /* sign=1 (positive) XOR 0x55 */
    if (sample < 0) {
        sample = -sample - 1;
        if (sample < 0) sample = 0;
        mask = 0x55u; /* sign=0 (negative) XOR 0x55 */
    }
    if (sample > ALAW_CLIP) {
        sample = ALAW_CLIP;
    }

    uint8_t seg = kBaseTables.seg_end_lut[static_cast<uint8_t>(sample >> 7)];
    uint8_t aval;
    if (seg >= 2) {
        aval = static_cast<uint8_t>((seg << 4) | ((sample >> (seg + 3)) & 0x0Fu));
    } else {
        /* seg 0 and seg 1 share shift=4 with seg bit encoded in bit 4 */
        uint8_t seg_bit = (sample >= 256) ? 0x10u : 0x00u;
        aval = static_cast<uint8_t>(seg_bit | ((sample >> 4) & 0x0Fu));
    }
    return static_cast<uint8_t>(aval ^ mask);
}

struct SnrStats {
    double snr_db;
    double seg_snr_db;
    int32_t max_abs_err;
    uint64_t signal_energy;
    uint64_t noise_energy;
};

inline double to_db10(double ratio) {
    static constexpr double INV_LN10 = 0.43429448190325182765;
    return 10.0 * log(ratio) * INV_LN10;
}

inline SnrStats measure_snr(const int16_t *orig, const int16_t *recon, size_t n, size_t frame_len) {
    uint64_t total_sig = 0;
    uint64_t total_err = 0;
    int32_t max_err = 0;

    double seg_sum_db = 0.0;
    size_t seg_count = 0;

    for (size_t offset = 0; offset < n; offset += frame_len) {
        size_t end = offset + frame_len;
        if (end > n) end = n;
        uint64_t fsig = 0;
        uint64_t ferr = 0;
        for (size_t i = offset; i < end; ++i) {
            int64_t s = orig[i];
            int64_t r = recon[i];
            int64_t d = s - r;
            int32_t ad = static_cast<int32_t>(d < 0 ? -d : d);
            if (ad > max_err) max_err = ad;
            fsig += static_cast<uint64_t>(s * s);
            ferr += static_cast<uint64_t>(d * d);
        }
        total_sig += fsig;
        total_err += ferr;
        if (fsig > 0 && ferr > 0) {
            seg_sum_db += to_db10(static_cast<double>(fsig) / static_cast<double>(ferr));
            ++seg_count;
        }
    }

    double overall_db = (total_err > 0)
        ? to_db10(static_cast<double>(total_sig) / static_cast<double>(total_err))
        : 99.0;
    double seg_db = (seg_count > 0) ? (seg_sum_db / static_cast<double>(seg_count)) : overall_db;
    return SnrStats{overall_db, seg_db, max_err, total_sig, total_err};
}

} /* namespace g711 */

#endif /* GLORP_G711_HPP */
