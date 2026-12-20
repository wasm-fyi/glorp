#ifndef PNM_HPP
#define PNM_HPP

#include <stddef.h>
#include <stdint.h>

enum class PnmFormat : uint8_t {
    P2_GrayAscii = 2,
    P3_RgbAscii  = 3,
    P5_GrayBin   = 5,
    P6_RgbBin    = 6,
};

struct PnmImage {
    PnmFormat format = PnmFormat::P6_RgbBin;
    uint32_t width = 0;
    uint32_t height = 0;
    uint32_t maxval = 255;
    uint16_t *rgb16 = nullptr; // Always expanded to 3 channels per pixel (R, G, B)
    size_t pixel_count = 0;
};

class ByteBuffer {
public:
    uint8_t *data = nullptr;
    size_t len = 0;
    size_t cap = 0;

    bool reserve(size_t needed);
    bool push_byte(uint8_t b);
    bool push_bytes(const void *src, size_t n);
    bool push_str(const char *s);
    bool push_u32_dec(uint32_t v);
};

bool pnm_parse(const uint8_t *data, size_t len, PnmImage &out);
bool pnm_tonemap_16_to_8(const PnmImage &src, float exposure, uint8_t *dst_rgb8);
bool pnm_write_binary(PnmFormat fmt, uint32_t width, uint32_t height, uint32_t maxval, const uint16_t *rgb16, ByteBuffer &out);
bool pnm_write_p3_ascii(uint32_t width, uint32_t height, uint32_t maxval, const uint16_t *rgb16, ByteBuffer &out);

#endif
