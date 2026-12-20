#include "pnm.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

bool ByteBuffer::reserve(size_t needed) {
    if (needed <= cap) return true;
    size_t new_cap = cap ? cap * 2 : 1024;
    while (new_cap < needed) new_cap *= 2;
    uint8_t *next = static_cast<uint8_t *>(glorp_realloc(data, new_cap));
    if (!next) return false;
    data = next;
    cap = new_cap;
    return true;
}

bool ByteBuffer::push_byte(uint8_t b) {
    if (!reserve(len + 1)) return false;
    data[len++] = b;
    return true;
}

bool ByteBuffer::push_bytes(const void *src, size_t n) {
    if (!reserve(len + n)) return false;
    memcpy(data + len, src, n);
    len += n;
    return true;
}

bool ByteBuffer::push_str(const char *s) {
    return push_bytes(s, strlen(s));
}

bool ByteBuffer::push_u32_dec(uint32_t v) {
    char tmp[16];
    size_t n = 0;
    if (v == 0) {
        return push_byte('0');
    }
    while (v > 0) {
        tmp[n++] = static_cast<char>('0' + (v % 10));
        v /= 10;
    }
    if (!reserve(len + n)) return false;
    for (size_t i = 0; i < n; i++) {
        data[len++] = static_cast<uint8_t>(tmp[n - 1 - i]);
    }
    return true;
}

namespace {

class PnmLexer {
public:
    PnmLexer(const uint8_t *buf, size_t len) : buf_(buf), len_(len), pos_(0) {}

    bool at_end() const { return pos_ >= len_; }
    size_t pos() const { return pos_; }

    static bool is_ws(uint8_t c) {
        return c == ' ' || c == '\t' || c == '\r' || c == '\n' || c == '\v' || c == '\f';
    }

    void skip_ws_and_comments() {
        while (pos_ < len_) {
            uint8_t c = buf_[pos_];
            if (is_ws(c)) {
                pos_++;
            } else if (c == '#') {
                while (pos_ < len_ && buf_[pos_] != '\n') pos_++;
            } else {
                break;
            }
        }
    }

    bool read_uint(uint32_t &out) {
        skip_ws_and_comments();
        if (pos_ >= len_) return false;
        uint8_t c = buf_[pos_];
        if (c < '0' || c > '9') return false;
        uint32_t acc = 0;
        while (pos_ < len_ && buf_[pos_] >= '0' && buf_[pos_] <= '9') {
            acc = acc * 10u + static_cast<uint32_t>(buf_[pos_] - '0');
            pos_++;
        }
        out = acc;
        return true;
    }

    bool consume_single_ws() {
        if (pos_ >= len_ || !is_ws(buf_[pos_])) return false;
        pos_++;
        return true;
    }

    const uint8_t *data() const { return buf_; }
    size_t remaining() const { return len_ - pos_; }

private:
    const uint8_t *buf_;
    size_t len_;
    size_t pos_;
};

static inline float linear_to_srgb(float c) {
    if (c <= 0.0f) return 0.0f;
    if (c >= 1.0f) return 1.0f;
    if (c <= 0.0031308f) return 12.92f * c;
    return 1.055f * powf(c, 1.0f / 2.4f) - 0.055f;
}

} // namespace

bool pnm_parse(const uint8_t *data, size_t len, PnmImage &out) {
    if (len < 3 || data[0] != 'P') return false;
    PnmFormat fmt;
    switch (data[1]) {
        case '2': fmt = PnmFormat::P2_GrayAscii; break;
        case '3': fmt = PnmFormat::P3_RgbAscii; break;
        case '5': fmt = PnmFormat::P5_GrayBin; break;
        case '6': fmt = PnmFormat::P6_RgbBin; break;
        default: return false;
    }

    PnmLexer lex(data + 2, len - 2);
    uint32_t w = 0, h = 0, maxval = 0;
    if (!lex.read_uint(w) || !lex.read_uint(h) || !lex.read_uint(maxval)) return false;
    if (w == 0 || h == 0 || maxval == 0 || maxval > 65535) return false;

    const size_t npix = static_cast<size_t>(w) * static_cast<size_t>(h);
    uint16_t *slab = static_cast<uint16_t *>(glorp_malloc(npix * 3 * sizeof(uint16_t)));
    if (!slab) return false;

    const bool is_gray = (fmt == PnmFormat::P2_GrayAscii || fmt == PnmFormat::P5_GrayBin);
    const bool is_bin = (fmt == PnmFormat::P5_GrayBin || fmt == PnmFormat::P6_RgbBin);

    if (!is_bin) {
        for (size_t i = 0; i < npix; i++) {
            if (is_gray) {
                uint32_t g = 0;
                if (!lex.read_uint(g)) return false;
                uint16_t v = static_cast<uint16_t>(g > maxval ? maxval : g);
                slab[i * 3 + 0] = v;
                slab[i * 3 + 1] = v;
                slab[i * 3 + 2] = v;
            } else {
                uint32_t r = 0, g = 0, b = 0;
                if (!lex.read_uint(r) || !lex.read_uint(g) || !lex.read_uint(b)) return false;
                slab[i * 3 + 0] = static_cast<uint16_t>(r > maxval ? maxval : r);
                slab[i * 3 + 1] = static_cast<uint16_t>(g > maxval ? maxval : g);
                slab[i * 3 + 2] = static_cast<uint16_t>(b > maxval ? maxval : b);
            }
        }
    } else {
        if (!lex.consume_single_ws()) return false;
        const size_t ch = is_gray ? 1 : 3;
        const size_t bpc = (maxval > 255) ? 2 : 1;
        const size_t expected_bytes = npix * ch * bpc;
        if (lex.remaining() < expected_bytes) return false;
        const uint8_t *p = lex.data() + lex.pos();
        for (size_t i = 0; i < npix; i++) {
            if (is_gray) {
                uint16_t v = (bpc == 2) ? static_cast<uint16_t>((p[0] << 8) | p[1]) : p[0];
                p += bpc;
                slab[i * 3 + 0] = v;
                slab[i * 3 + 1] = v;
                slab[i * 3 + 2] = v;
            } else {
                for (size_t c = 0; c < 3; c++) {
                    uint16_t v = (bpc == 2) ? static_cast<uint16_t>((p[0] << 8) | p[1]) : p[0];
                    p += bpc;
                    slab[i * 3 + c] = v;
                }
            }
        }
    }

    out.format = fmt;
    out.width = w;
    out.height = h;
    out.maxval = maxval;
    out.rgb16 = slab;
    out.pixel_count = npix;
    return true;
}

bool pnm_tonemap_16_to_8(const PnmImage &src, float exposure, uint8_t *dst_rgb8) {
    if (!src.rgb16 || !dst_rgb8) return false;
    const float inv_max = 1.0f / static_cast<float>(src.maxval);
    const size_t n = src.pixel_count;
    for (size_t i = 0; i < n; i++) {
        float r = static_cast<float>(src.rgb16[i * 3 + 0]) * inv_max * exposure;
        float g = static_cast<float>(src.rgb16[i * 3 + 1]) * inv_max * exposure;
        float b = static_cast<float>(src.rgb16[i * 3 + 2]) * inv_max * exposure;

        // Luminance-preserving Reinhard operator + IEC sRGB gamma transfer
        float lum = 0.2126f * r + 0.7152f * g + 0.0722f * b;
        float mapped_lum = lum / (1.0f + lum);
        float scale = (lum > 1e-6f) ? (mapped_lum / lum) : 0.0f;

        float sr = linear_to_srgb(r * scale);
        float sg = linear_to_srgb(g * scale);
        float sb = linear_to_srgb(b * scale);

        dst_rgb8[i * 3 + 0] = static_cast<uint8_t>(sr * 255.0f + 0.5f);
        dst_rgb8[i * 3 + 1] = static_cast<uint8_t>(sg * 255.0f + 0.5f);
        dst_rgb8[i * 3 + 2] = static_cast<uint8_t>(sb * 255.0f + 0.5f);
    }
    return true;
}

bool pnm_write_binary(PnmFormat fmt, uint32_t width, uint32_t height, uint32_t maxval, const uint16_t *rgb16, ByteBuffer &out) {
    if (fmt != PnmFormat::P5_GrayBin && fmt != PnmFormat::P6_RgbBin) return false;
    if (!out.push_str(fmt == PnmFormat::P5_GrayBin ? "P5\n" : "P6\n")) return false;
    if (!out.push_u32_dec(width) || !out.push_byte(' ')) return false;
    if (!out.push_u32_dec(height) || !out.push_byte('\n')) return false;
    if (!out.push_u32_dec(maxval) || !out.push_byte('\n')) return false;

    const size_t npix = static_cast<size_t>(width) * static_cast<size_t>(height);
    const bool two_byte = (maxval > 255);
    const bool gray = (fmt == PnmFormat::P5_GrayBin);
    if (!out.reserve(out.len + npix * (gray ? 1 : 3) * (two_byte ? 2 : 1))) return false;

    for (size_t i = 0; i < npix; i++) {
        if (gray) {
            uint16_t v = rgb16[i * 3];
            if (two_byte) {
                out.data[out.len++] = static_cast<uint8_t>(v >> 8);
                out.data[out.len++] = static_cast<uint8_t>(v & 0xFF);
            } else {
                out.data[out.len++] = static_cast<uint8_t>(v & 0xFF);
            }
        } else {
            for (size_t c = 0; c < 3; c++) {
                uint16_t v = rgb16[i * 3 + c];
                if (two_byte) {
                    out.data[out.len++] = static_cast<uint8_t>(v >> 8);
                    out.data[out.len++] = static_cast<uint8_t>(v & 0xFF);
                } else {
                    out.data[out.len++] = static_cast<uint8_t>(v & 0xFF);
                }
            }
        }
    }
    return true;
}

bool pnm_write_p3_ascii(uint32_t width, uint32_t height, uint32_t maxval, const uint16_t *rgb16, ByteBuffer &out) {
    if (!out.push_str("P3\n# glorp Netpbm P3 ASCII stream\n")) return false;
    if (!out.push_u32_dec(width) || !out.push_byte(' ')) return false;
    if (!out.push_u32_dec(height) || !out.push_byte('\n')) return false;
    if (!out.push_u32_dec(maxval) || !out.push_byte('\n')) return false;

    const size_t npix = static_cast<size_t>(width) * static_cast<size_t>(height);
    for (size_t i = 0; i < npix; i++) {
        if (!out.push_u32_dec(rgb16[i * 3 + 0]) || !out.push_byte(' ')) return false;
        if (!out.push_u32_dec(rgb16[i * 3 + 1]) || !out.push_byte(' ')) return false;
        if (!out.push_u32_dec(rgb16[i * 3 + 2])) return false;
        if (!out.push_byte(((i + 1) % 8 == 0) ? '\n' : ' ')) return false;
    }
    return true;
}
