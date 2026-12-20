#ifndef TGA_H
#define TGA_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#define TGA_HEADER_SIZE 18u
#define TGA_TYPE_UNCOMPRESSED_RGB 2u
#define TGA_TYPE_RLE_RGB 10u
#define TGA_DESC_TOP_ORIGIN 0x20u

typedef struct {
    uint8_t id_length;
    uint8_t color_map_type;
    uint8_t image_type;
    uint16_t cmap_first;
    uint16_t cmap_length;
    uint8_t cmap_entry_size;
    uint16_t x_origin;
    uint16_t y_origin;
    uint16_t width;
    uint16_t height;
    uint8_t pixel_depth;
    uint8_t image_descriptor;
} TgaHeader;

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
);

uint8_t *tga_decode(
    const uint8_t *data,
    size_t size,
    TgaHeader *out_hdr
);

#endif /* TGA_H */
