#include "fits.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

#include <stdio.h>
#include <string.h>
#include <wasm_simd128.h>

namespace fits {

HeaderBuilder::HeaderBuilder(uint8_t *buf, size_t cap)
    : buf_(buf), cap_(cap), pos_(0), card_count_(0) {}

void HeaderBuilder::pushCard(const char *card80) {
    if (pos_ + kCardSize > cap_) return;
    memcpy(buf_ + pos_, card80, kCardSize);
    pos_ += kCardSize;
    card_count_++;
}

static void formatKey8(char out[8], const char *key) {
    memset(out, ' ', 8);
    for (int i = 0; i < 8 && key[i] != '\0'; ++i) {
        char c = key[i];
        if (c >= 'a' && c <= 'z') c = static_cast<char>(c - 'a' + 'A');
        out[i] = c;
    }
}

static void appendComment(char card[80], size_t start_col, const char *comment) {
    if (!comment || !comment[0] || start_col >= 78) return;
    size_t pos = start_col;
    card[pos++] = ' ';
    card[pos++] = '/';
    card[pos++] = ' ';
    for (size_t i = 0; comment[i] != '\0' && pos < 80; ++i) {
        card[pos++] = comment[i];
    }
}

void HeaderBuilder::addLogical(const char *key, bool val, const char *comment) {
    char card[80];
    memset(card, ' ', 80);
    formatKey8(card, key);
    card[8] = '=';
    card[9] = ' ';
    card[29] = val ? 'T' : 'F';
    appendComment(card, 30, comment);
    pushCard(card);
}

void HeaderBuilder::addInt(const char *key, int64_t val, const char *comment) {
    char card[80];
    memset(card, ' ', 80);
    formatKey8(card, key);
    card[8] = '=';
    card[9] = ' ';

    char num[24];
    snprintf(num, sizeof(num), "%lld", static_cast<long long>(val));
    size_t nlen = strlen(num);
    if (nlen > 20) nlen = 20;
    memcpy(card + (30 - nlen), num, nlen);
    appendComment(card, 30, comment);
    pushCard(card);
}

void HeaderBuilder::addReal(const char *key, double val, const char *comment) {
    char card[80];
    memset(card, ' ', 80);
    formatKey8(card, key);
    card[8] = '=';
    card[9] = ' ';

    char num[32];
    snprintf(num, sizeof(num), "%.6f", val);
    size_t nlen = strlen(num);
    if (nlen > 20) nlen = 20;
    memcpy(card + (30 - nlen), num, nlen);
    appendComment(card, 30, comment);
    pushCard(card);
}

void HeaderBuilder::addString(const char *key, const char *val, const char *comment) {
    char card[80];
    memset(card, ' ', 80);
    formatKey8(card, key);
    card[8] = '=';
    card[9] = ' ';

    size_t vlen = strlen(val);
    if (vlen < 8) {
        card[10] = '\'';
        memcpy(card + 11, val, vlen);
        size_t pos = 11 + vlen;
        while (pos < 19) card[pos++] = ' ';
        card[pos++] = '\'';
        appendComment(card, pos, comment);
    } else {
        card[10] = '\'';
        size_t copy_len = vlen > 67 ? 67 : vlen;
        memcpy(card + 11, val, copy_len);
        size_t pos = 11 + copy_len;
        card[pos++] = '\'';
        appendComment(card, pos, comment);
    }
    pushCard(card);
}

void HeaderBuilder::addComment(const char *kind, const char *text) {
    char card[80];
    memset(card, ' ', 80);
    formatKey8(card, kind);
    size_t tlen = strlen(text);
    if (tlen > 71) tlen = 71;
    memcpy(card + 9, text, tlen);
    pushCard(card);
}

uint32_t HeaderBuilder::finish() {
    char end_card[80];
    memset(end_card, ' ', 80);
    end_card[0] = 'E';
    end_card[1] = 'N';
    end_card[2] = 'D';
    pushCard(end_card);
    pos_ = fits_pad_block(buf_, pos_, ' ');
    return pos_;
}

void packBigEndianI16Simd(const int16_t *src, uint8_t *dst, size_t count) {
    const v128_t bswap16 = wasm_i8x16_const(1, 0, 3, 2, 5, 4, 7, 6, 9, 8, 11, 10, 13, 12, 15, 14);
    const uint8_t *sbytes = reinterpret_cast<const uint8_t *>(src);
    size_t i = 0;
    for (; i + 8 <= count; i += 8) {
        v128_t v = wasm_v128_load(sbytes + i * 2);
        v128_t be = wasm_i8x16_relaxed_swizzle(v, bswap16);
        wasm_v128_store(dst + i * 2, be);
    }
    for (; i < count; ++i) {
        uint16_t u = static_cast<uint16_t>(src[i]);
        dst[i * 2 + 0] = static_cast<uint8_t>(u >> 8);
        dst[i * 2 + 1] = static_cast<uint8_t>(u & 0xFFu);
    }
}

void packBigEndianF32Simd(const float *src, uint8_t *dst, size_t count) {
    const v128_t bswap32 = wasm_i8x16_const(3, 2, 1, 0, 7, 6, 5, 4, 11, 10, 9, 8, 15, 14, 13, 12);
    const uint8_t *sbytes = reinterpret_cast<const uint8_t *>(src);
    size_t i = 0;
    for (; i + 4 <= count; i += 4) {
        v128_t v = wasm_v128_load(sbytes + i * 4);
        v128_t be = wasm_i8x16_relaxed_swizzle(v, bswap32);
        wasm_v128_store(dst + i * 4, be);
    }
    for (; i < count; ++i) {
        uint32_t u = 0;
        memcpy(&u, src + i, 4);
        dst[i * 4 + 0] = static_cast<uint8_t>(u >> 24);
        dst[i * 4 + 1] = static_cast<uint8_t>((u >> 16) & 0xFFu);
        dst[i * 4 + 2] = static_cast<uint8_t>((u >> 8) & 0xFFu);
        dst[i * 4 + 3] = static_cast<uint8_t>(u & 0xFFu);
    }
}

float unpackAndCalibrateI16Simd(const uint8_t *src, float *dst, size_t count,
                                 float bscale, float bzero, uint64_t *digest_out) {
    const v128_t bswap16 = wasm_i8x16_const(1, 0, 3, 2, 5, 4, 7, 6, 9, 8, 11, 10, 13, 12, 15, 14);
    const v128_t vscale = wasm_f32x4_splat(bscale);
    const v128_t vzero = wasm_f32x4_splat(bzero);
    v128_t vsum = wasm_f32x4_splat(0.0f);

    size_t i = 0;
    for (; i + 8 <= count; i += 8) {
        v128_t raw_be = wasm_v128_load(src + i * 2);
        v128_t raw_le = wasm_i8x16_relaxed_swizzle(raw_be, bswap16);
        v128_t lo32 = wasm_i32x4_extend_low_i16x8(raw_le);
        v128_t hi32 = wasm_i32x4_extend_high_i16x8(raw_le);

        v128_t flo = wasm_f32x4_relaxed_madd(wasm_f32x4_convert_i32x4(lo32), vscale, vzero);
        v128_t fhi = wasm_f32x4_relaxed_madd(wasm_f32x4_convert_i32x4(hi32), vscale, vzero);
        wasm_v128_store(dst + i, flo);
        wasm_v128_store(dst + i + 4, fhi);
        vsum = wasm_f32x4_add(vsum, wasm_f32x4_add(flo, fhi));
    }

    float acc[4];
    wasm_v128_store(acc, vsum);
    float total = acc[0] + acc[1] + acc[2] + acc[3];

    for (; i < count; ++i) {
        int16_t s = static_cast<int16_t>((static_cast<uint16_t>(src[i * 2]) << 8) | src[i * 2 + 1]);
        float val = static_cast<float>(s) * bscale + bzero;
        dst[i] = val;
        total += val;
    }

    *digest_out = XXH64(dst, count * sizeof(float), 0xF175DA7AULL);
    return total;
}

float unpackAndCalibrateF32Simd(const uint8_t *src, float *dst, size_t count,
                                 float bscale, float bzero, uint64_t *digest_out) {
    const v128_t bswap32 = wasm_i8x16_const(3, 2, 1, 0, 7, 6, 5, 4, 11, 10, 9, 8, 15, 14, 13, 12);
    const v128_t vscale = wasm_f32x4_splat(bscale);
    const v128_t vzero = wasm_f32x4_splat(bzero);
    v128_t vsum = wasm_f32x4_splat(0.0f);

    size_t i = 0;
    for (; i + 4 <= count; i += 4) {
        v128_t raw_be = wasm_v128_load(src + i * 4);
        v128_t raw_le = wasm_i8x16_relaxed_swizzle(raw_be, bswap32);
        v128_t cal = wasm_f32x4_relaxed_madd(raw_le, vscale, vzero);
        wasm_v128_store(dst + i, cal);
        vsum = wasm_f32x4_add(vsum, cal);
    }

    float acc[4];
    wasm_v128_store(acc, vsum);
    float total = acc[0] + acc[1] + acc[2] + acc[3];

    for (; i < count; ++i) {
        uint32_t u = (static_cast<uint32_t>(src[i * 4]) << 24) |
                     (static_cast<uint32_t>(src[i * 4 + 1]) << 16) |
                     (static_cast<uint32_t>(src[i * 4 + 2]) << 8) |
                     static_cast<uint32_t>(src[i * 4 + 3]);
        float f = 0.0f;
        memcpy(&f, &u, 4);
        float val = f * bscale + bzero;
        dst[i] = val;
        total += val;
    }

    *digest_out = XXH64(dst, count * sizeof(float), 0xF175F320ULL);
    return total;
}

static bool keyEquals(const uint8_t *card, const char *k) {
    char fmt[8];
    formatKey8(fmt, k);
    return memcmp(card, fmt, 8) == 0;
}

static int64_t parseCardInt(const uint8_t *card) {
    int i = 10;
    while (i < 80 && card[i] == ' ') ++i;
    bool neg = false;
    if (i < 80 && (card[i] == '-' || card[i] == '+')) {
        neg = (card[i] == '-');
        ++i;
    }
    int64_t val = 0;
    while (i < 80 && card[i] >= '0' && card[i] <= '9') {
        val = val * 10 + (card[i] - '0');
        ++i;
    }
    return neg ? -val : val;
}

static double parseCardReal(const uint8_t *card) {
    int i = 10;
    while (i < 80 && card[i] == ' ') ++i;
    bool neg = false;
    if (i < 80 && (card[i] == '-' || card[i] == '+')) {
        neg = (card[i] == '-');
        ++i;
    }
    double val = 0.0;
    while (i < 80 && card[i] >= '0' && card[i] <= '9') {
        val = val * 10.0 + static_cast<double>(card[i] - '0');
        ++i;
    }
    if (i < 80 && card[i] == '.') {
        ++i;
        double scale = 0.1;
        while (i < 80 && card[i] >= '0' && card[i] <= '9') {
            val += static_cast<double>(card[i] - '0') * scale;
            scale *= 0.1;
            ++i;
        }
    }
    return neg ? -val : val;
}

static bool parseCardBool(const uint8_t *card) {
    for (int i = 10; i < 80; ++i) {
        if (card[i] == '/') break;
        if (card[i] == 'T') return true;
        if (card[i] == 'F') return false;
    }
    return false;
}

bool parseHduHeader(const uint8_t *stream, size_t stream_len, size_t offset,
                    HduSummary *out_summary, size_t *out_data_offset) {
    memset(out_summary, 0, sizeof(*out_summary));
    out_summary->bscale = 1.0f;
    out_summary->bzero = 0.0f;
    out_summary->gcount = 1;

    bool found_end = false;
    size_t pos = offset;
    while (pos + kBlockSize <= stream_len) {
        out_summary->header_blocks++;
        for (size_t c = 0; c < kCardsPerBlock; ++c) {
            const uint8_t *card = stream + pos + c * kCardSize;
            int32_t kind = fits_classify_card(card);
            if (kind == 0) return false;
            if (!found_end) {
                out_summary->card_count++;
                if (kind == 2) {
                    found_end = true;
                } else if (kind == 1) {
                    if (keyEquals(card, "SIMPLE")) out_summary->is_primary = parseCardBool(card);
                    else if (keyEquals(card, "BITPIX")) out_summary->bitpix = static_cast<int32_t>(parseCardInt(card));
                    else if (keyEquals(card, "NAXIS")) out_summary->naxis = static_cast<int32_t>(parseCardInt(card));
                    else if (keyEquals(card, "NAXIS1")) out_summary->naxis1 = static_cast<int32_t>(parseCardInt(card));
                    else if (keyEquals(card, "NAXIS2")) out_summary->naxis2 = static_cast<int32_t>(parseCardInt(card));
                    else if (keyEquals(card, "PCOUNT")) out_summary->pcount = static_cast<int32_t>(parseCardInt(card));
                    else if (keyEquals(card, "GCOUNT")) out_summary->gcount = static_cast<int32_t>(parseCardInt(card));
                    else if (keyEquals(card, "BSCALE")) out_summary->bscale = static_cast<float>(parseCardReal(card));
                    else if (keyEquals(card, "BZERO")) out_summary->bzero = static_cast<float>(parseCardReal(card));
                }
            }
        }
        pos += kBlockSize;
        if (found_end) break;
    }

    if (!found_end) return false;
    *out_data_offset = pos;

    uint32_t elem_bytes = static_cast<uint32_t>(out_summary->bitpix < 0 ? -out_summary->bitpix : out_summary->bitpix) / 8u;
    uint32_t pixels = (out_summary->naxis >= 2)
        ? static_cast<uint32_t>(out_summary->naxis1) * static_cast<uint32_t>(out_summary->naxis2)
        : static_cast<uint32_t>(out_summary->naxis1);
    out_summary->data_bytes = (pixels + static_cast<uint32_t>(out_summary->pcount)) *
                              static_cast<uint32_t>(out_summary->gcount) * elem_bytes;
    out_summary->data_blocks = (out_summary->data_bytes + kBlockSize - 1u) / kBlockSize;
    return true;
}

} // namespace fits

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    // Allocate FITS output file buffer (enough for primary + image extension HDUs)
    constexpr size_t kFileCap = 256u * 1024u;
    uint8_t *file_buf = static_cast<uint8_t *>(glorp_malloc(kFileCap));

    // Primary HDU: 128 x 96 signed 16-bit CCD image (24,576 bytes -> 9 data blocks = 25,920 bytes)
    constexpr size_t kPrimW = 128;
    constexpr size_t kPrimH = 96;
    constexpr size_t kPrimCount = kPrimW * kPrimH;

    fits::HeaderBuilder hb0(file_buf, kFileCap);
    hb0.addLogical("SIMPLE", true, "conforms to FITS standard 4.0");
    hb0.addInt("BITPIX", 16, "16-bit two's complement integers");
    hb0.addInt("NAXIS", 2, "number of data axes");
    hb0.addInt("NAXIS1", kPrimW, "detector columns");
    hb0.addInt("NAXIS2", kPrimH, "detector rows");
    hb0.addLogical("EXTEND", true, "FITS dataset may contain extensions");
    hb0.addReal("BSCALE", 0.125, "linear intensity gain");
    hb0.addReal("BZERO", 32768.0, "unsigned offset zero point");
    hb0.addString("OBJECT", "NGC-7000-NORTH-AMERICA", "target nebula field");
    hb0.addString("TELESCOP", "VERA-RUBIN-SIM", "observatory facility");
    hb0.addString("INSTRUME", "LSSTCAM-CH04", "focal plane raft");
    hb0.addString("FILTER", "r-band", "photometric bandpass");
    hb0.addString("DATE-OBS", "2026-08-14T04:22:18.500", "UTC exposure start");
    hb0.addReal("EXPTIME", 30.0, "exposure duration (seconds)");
    hb0.addReal("CRPIX1", 64.5, "WCS reference pixel X");
    hb0.addReal("CRPIX2", 48.5, "WCS reference pixel Y");
    hb0.addReal("CRVAL1", 314.6875, "RA (deg) at reference pixel");
    hb0.addReal("CRVAL2", 44.3312, "Dec (deg) at reference pixel");
    hb0.addString("CTYPE1", "RA---TAN", "gnomonic projection");
    hb0.addString("CTYPE2", "DEC--TAN", "gnomonic projection");
    hb0.addComment("COMMENT", "Calibrated bias-subtracted science exposure frame");
    hb0.addComment("HISTORY", "Flat-fielded and dark-corrected via glorp pipeline v3");
    uint32_t prim_hdr_len = hb0.finish();

    int16_t *prim_pixels = static_cast<int16_t *>(glorp_malloc(kPrimCount * sizeof(int16_t)));
    uint64_t rng = 0x464954535F383043ULL;
    for (size_t y = 0; y < kPrimH; ++y) {
        for (size_t x = 0; x < kPrimW; ++x) {
            int32_t dx = static_cast<int32_t>(x) - 64;
            int32_t dy = static_cast<int32_t>(y) - 48;
            int32_t star = 24000 / (1 + (dx * dx + dy * dy) / 16);
            int32_t noise = static_cast<int32_t>(glorp_splitmix64(&rng) & 0x3FFu) - 512;
            prim_pixels[y * kPrimW + x] = static_cast<int16_t>(-20000 + star + noise);
        }
    }
    fits::packBigEndianI16Simd(prim_pixels, file_buf + prim_hdr_len, kPrimCount);
    uint32_t prim_total = prim_hdr_len + fits_pad_block(file_buf + prim_hdr_len, kPrimCount * 2u, 0);

    // Extension HDU: 64 x 64 IEEE-754 float32 variance/flux-error map (16,384 bytes -> 6 data blocks)
    constexpr size_t kExtW = 64;
    constexpr size_t kExtH = 64;
    constexpr size_t kExtCount = kExtW * kExtH;

    fits::HeaderBuilder hb1(file_buf + prim_total, kFileCap - prim_total);
    hb1.addString("XTENSION", "IMAGE", "IMAGE extension");
    hb1.addInt("BITPIX", -32, "IEEE single-precision floating point");
    hb1.addInt("NAXIS", 2, "2D variance plane");
    hb1.addInt("NAXIS1", kExtW, "columns");
    hb1.addInt("NAXIS2", kExtH, "rows");
    hb1.addInt("PCOUNT", 0, "no random group parameters");
    hb1.addInt("GCOUNT", 1, "one data group");
    hb1.addString("EXTNAME", "VARIANCE", "per-pixel variance map");
    hb1.addReal("BSCALE", 1.0, "unit scale");
    hb1.addReal("BZERO", 0.25, "pedestal offset");
    uint32_t ext_hdr_len = hb1.finish();

    float *ext_pixels = static_cast<float *>(glorp_malloc(kExtCount * sizeof(float)));
    for (size_t i = 0; i < kExtCount; ++i) {
        ext_pixels[i] = 1.5f + static_cast<float>(glorp_splitmix64(&rng) & 0xFFu) * 0.0625f;
    }
    fits::packBigEndianF32Simd(ext_pixels, file_buf + prim_total + ext_hdr_len, kExtCount);
    uint32_t ext_data_padded = fits_pad_block(file_buf + prim_total + ext_hdr_len, kExtCount * 4u, 0);
    uint32_t total_file_bytes = prim_total + ext_hdr_len + ext_data_padded;

    // Parse and verify both HDUs from serialized 2880-byte block stream
    fits::HduSummary s0{}, s1{};
    size_t data_off0 = 0, data_off1 = 0;
    if (!fits::parseHduHeader(file_buf, total_file_bytes, 0, &s0, &data_off0)) return 0xBAD1ULL;

    size_t hdu1_off = data_off0 + s0.data_blocks * fits::kBlockSize;
    if (!fits::parseHduHeader(file_buf, total_file_bytes, hdu1_off, &s1, &data_off1)) return 0xBAD2ULL;

    float *cal0 = static_cast<float *>(glorp_malloc(kPrimCount * sizeof(float)));
    float *cal1 = static_cast<float *>(glorp_malloc(kExtCount * sizeof(float)));

    s0.calibrated_sum = fits::unpackAndCalibrateI16Simd(
        file_buf + data_off0, cal0, kPrimCount, s0.bscale, s0.bzero, &s0.pixel_digest);
    s1.calibrated_sum = fits::unpackAndCalibrateF32Simd(
        file_buf + data_off1, cal1, kExtCount, s1.bscale, s1.bzero, &s1.pixel_digest);

    uint64_t digest = glorp_fnv1a64_init();
    digest = glorp_fnv1a64_u64(digest, XXH64(file_buf, total_file_bytes, 0x28802880ULL));
    digest = glorp_fnv1a64_u64(digest, total_file_bytes);
    digest = glorp_fnv1a64_u64(digest, s0.card_count);
    digest = glorp_fnv1a64_u64(digest, s0.header_blocks);
    digest = glorp_fnv1a64_u64(digest, s0.data_blocks);
    digest = glorp_fnv1a64_u64(digest, s0.pixel_digest);
    digest = glorp_fnv1a64_u64(digest, s1.card_count);
    digest = glorp_fnv1a64_u64(digest, s1.pixel_digest);

    uint32_t sum0_bits = 0, sum1_bits = 0;
    memcpy(&sum0_bits, &s0.calibrated_sum, 4);
    memcpy(&sum1_bits, &s1.calibrated_sum, 4);
    digest = glorp_fnv1a64_u64(digest, sum0_bits);
    digest = glorp_fnv1a64_u64(digest, sum1_bits);

    return digest;
}
