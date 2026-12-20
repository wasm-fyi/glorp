#include "tga.h"
#include <stdlib.h>

static inline void write_le16(uint8_t *dst, uint16_t v) {
    dst[0] = (uint8_t)(v & 0xffu);
    dst[1] = (uint8_t)((v >> 8) & 0xffu);
}

static inline uint16_t read_le16(const uint8_t *src) {
    return (uint16_t)src[0] | ((uint16_t)src[1] << 8);
}

static inline void rgba_to_tga_pixel(const uint8_t *rgba, uint8_t *dst, size_t bytes_pp) {
    dst[0] = rgba[2]; /* B */
    dst[1] = rgba[1]; /* G */
    dst[2] = rgba[0]; /* R */
    if (bytes_pp == 4u) {
        dst[3] = rgba[3]; /* A */
    }
}

static inline void tga_pixel_to_rgba(const uint8_t *src, uint8_t *rgba, size_t bytes_pp) {
    rgba[0] = src[2]; /* R */
    rgba[1] = src[1]; /* G */
    rgba[2] = src[0]; /* B */
    rgba[3] = (bytes_pp == 4u) ? src[3] : 255u;
}

static inline bool pixels_equal(const uint8_t *a, const uint8_t *b, size_t bytes_pp) {
    if (a[0] != b[0] || a[1] != b[1] || a[2] != b[2]) return false;
    if (bytes_pp == 4u && a[3] != b[3]) return false;
    return true;
}

uint8_t *tga_encode(
    const uint8_t *rgba,
    uint16_t width,
    uint16_t height,
    uint8_t bpp,
    bool use_rle,
    bool top_origin,
    const uint8_t *image_id,
    uint8_t id_len,
    size_t *out_size
) {
    if (!rgba || width == 0 || height == 0 || (bpp != 24u && bpp != 32u)) {
        return NULL;
    }
    size_t bytes_pp = (size_t)(bpp / 8u);
    size_t npixels = (size_t)width * (size_t)height;
    /* Worst-case RLE size: every pixel could have a 1-byte packet header */
    size_t max_payload = use_rle ? (npixels * (bytes_pp + 1u) + (size_t)height) : (npixels * bytes_pp);
    size_t cap = TGA_HEADER_SIZE + (size_t)id_len + max_payload;
    uint8_t *out = (uint8_t *)malloc(cap);
    if (!out) return NULL;

    for (size_t i = 0; i < TGA_HEADER_SIZE; i++) out[i] = 0;
    out[0] = id_len;
    out[1] = 0; /* no color map */
    out[2] = use_rle ? TGA_TYPE_RLE_RGB : TGA_TYPE_UNCOMPRESSED_RGB;
    write_le16(out + 12, width);
    write_le16(out + 14, height);
    out[16] = bpp;
    out[17] = (uint8_t)((top_origin ? TGA_DESC_TOP_ORIGIN : 0u) | (bpp == 32u ? 8u : 0u));

    size_t pos = TGA_HEADER_SIZE;
    for (uint8_t i = 0; i < id_len; i++) {
        out[pos++] = image_id ? image_id[i] : 0;
    }

    for (uint16_t row = 0; row < height; row++) {
        uint16_t src_y = top_origin ? row : (uint16_t)(height - 1u - row);
        const uint8_t *row_ptr = rgba + ((size_t)src_y * (size_t)width) * 4u;

        if (!use_rle) {
            for (uint16_t x = 0; x < width; x++) {
                rgba_to_tga_pixel(row_ptr + (size_t)x * 4u, out + pos, bytes_pp);
                pos += bytes_pp;
            }
            continue;
        }

        /* Type-10 RLE packetization strictly within the current scanline */
        uint16_t x = 0;
        while (x < width) {
            const uint8_t *px0 = row_ptr + (size_t)x * 4u;
            if (x + 1u < width && pixels_equal(px0, row_ptr + (size_t)(x + 1u) * 4u, bytes_pp)) {
                uint16_t run = 2u;
                while (run < 128u && (uint16_t)(x + run) < width &&
                       pixels_equal(px0, row_ptr + (size_t)(x + run) * 4u, bytes_pp)) {
                    run++;
                }
                out[pos++] = (uint8_t)(0x80u | (run - 1u));
                rgba_to_tga_pixel(px0, out + pos, bytes_pp);
                pos += bytes_pp;
                x = (uint16_t)(x + run);
            } else {
                uint16_t raw = 1u;
                while (raw < 128u && (uint16_t)(x + raw) < width) {
                    if ((uint16_t)(x + raw + 1u) < width &&
                        pixels_equal(row_ptr + (size_t)(x + raw) * 4u,
                                     row_ptr + (size_t)(x + raw + 1u) * 4u, bytes_pp)) {
                        break;
                    }
                    raw++;
                }
                out[pos++] = (uint8_t)(raw - 1u);
                for (uint16_t k = 0; k < raw; k++) {
                    rgba_to_tga_pixel(row_ptr + (size_t)(x + k) * 4u, out + pos, bytes_pp);
                    pos += bytes_pp;
                }
                x = (uint16_t)(x + raw);
            }
        }
    }

    *out_size = pos;
    return out;
}

uint8_t *tga_decode(const uint8_t *data, size_t size, TgaHeader *out_hdr) {
    if (!data || size < TGA_HEADER_SIZE) return NULL;

    TgaHeader hdr;
    hdr.id_length = data[0];
    hdr.color_map_type = data[1];
    hdr.image_type = data[2];
    hdr.cmap_first = read_le16(data + 3);
    hdr.cmap_length = read_le16(data + 5);
    hdr.cmap_entry_size = data[7];
    hdr.x_origin = read_le16(data + 8);
    hdr.y_origin = read_le16(data + 10);
    hdr.width = read_le16(data + 12);
    hdr.height = read_le16(data + 14);
    hdr.pixel_depth = data[16];
    hdr.image_descriptor = data[17];

    if (out_hdr) *out_hdr = hdr;

    if (hdr.color_map_type != 0 || hdr.width == 0 || hdr.height == 0) return NULL;
    if (hdr.image_type != TGA_TYPE_UNCOMPRESSED_RGB && hdr.image_type != TGA_TYPE_RLE_RGB) return NULL;
    if (hdr.pixel_depth != 24u && hdr.pixel_depth != 32u) return NULL;

    size_t pos = TGA_HEADER_SIZE + (size_t)hdr.id_length;
    if (pos > size) return NULL;

    size_t bytes_pp = (size_t)(hdr.pixel_depth / 8u);
    size_t npixels = (size_t)hdr.width * (size_t)hdr.height;
    uint8_t *rgba = (uint8_t *)malloc(npixels * 4u);
    if (!rgba) return NULL;

    bool top_origin = (hdr.image_descriptor & TGA_DESC_TOP_ORIGIN) != 0;

    if (hdr.image_type == TGA_TYPE_UNCOMPRESSED_RGB) {
        if (pos + npixels * bytes_pp > size) {
            free(rgba);
            return NULL;
        }
        for (uint16_t row = 0; row < hdr.height; row++) {
            uint16_t dst_y = top_origin ? row : (uint16_t)(hdr.height - 1u - row);
            uint8_t *dst_row = rgba + ((size_t)dst_y * (size_t)hdr.width) * 4u;
            for (uint16_t x = 0; x < hdr.width; x++) {
                tga_pixel_to_rgba(data + pos, dst_row + (size_t)x * 4u, bytes_pp);
                pos += bytes_pp;
            }
        }
        return rgba;
    }

    /* Type-10 RLE decoding with top/bottom scanline placement */
    size_t decoded = 0;
    while (decoded < npixels) {
        if (pos >= size) {
            free(rgba);
            return NULL;
        }
        uint8_t pkt = data[pos++];
        size_t count = (size_t)(pkt & 0x7fu) + 1u;
        if (decoded + count > npixels) {
            free(rgba);
            return NULL;
        }
        if (pkt & 0x80u) {
            if (pos + bytes_pp > size) {
                free(rgba);
                return NULL;
            }
            const uint8_t *px = data + pos;
            pos += bytes_pp;
            for (size_t k = 0; k < count; k++) {
                size_t idx = decoded + k;
                uint16_t row = (uint16_t)(idx / (size_t)hdr.width);
                uint16_t col = (uint16_t)(idx % (size_t)hdr.width);
                uint16_t dst_y = top_origin ? row : (uint16_t)(hdr.height - 1u - row);
                uint8_t *dst = rgba + ((size_t)dst_y * (size_t)hdr.width + (size_t)col) * 4u;
                tga_pixel_to_rgba(px, dst, bytes_pp);
            }
        } else {
            if (pos + count * bytes_pp > size) {
                free(rgba);
                return NULL;
            }
            for (size_t k = 0; k < count; k++) {
                size_t idx = decoded + k;
                uint16_t row = (uint16_t)(idx / (size_t)hdr.width);
                uint16_t col = (uint16_t)(idx % (size_t)hdr.width);
                uint16_t dst_y = top_origin ? row : (uint16_t)(hdr.height - 1u - row);
                uint8_t *dst = rgba + ((size_t)dst_y * (size_t)hdr.width + (size_t)col) * 4u;
                tga_pixel_to_rgba(data + pos, dst, bytes_pp);
                pos += bytes_pp;
            }
        }
        decoded += count;
    }

    return rgba;
}
