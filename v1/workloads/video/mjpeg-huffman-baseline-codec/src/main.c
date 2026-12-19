#include "mjpeg.h"
#include "glorp_shim.h"
#include "xxhash.h"

#include <stdint.h>

#define FRAME_W 96
#define FRAME_H 64
#define FRAME_RGB_BYTES (FRAME_W * FRAME_H * 3)
#define JPEG_BUF_CAP 65536

static void synthesize_camera_frame(uint8_t* rgb, uint32_t frame_idx) {
    for (uint16_t y = 0; y < FRAME_H; y++) {
        for (uint16_t x = 0; x < FRAME_W; x++) {
            size_t idx = ((size_t)y * FRAME_W + x) * 3u;
            uint32_t mx = x + frame_idx * 7u;
            uint32_t my = y + frame_idx * 5u;
            uint8_t r, g, b;

            if (y < 16) {
                /* SMPTE-style color bar header */
                uint32_t bar = (x * 6u) / FRAME_W;
                r = (bar == 0 || bar == 2 || bar == 4) ? 220 : 35;
                g = (bar == 0 || bar == 1 || bar == 3) ? 210 : 40;
                b = (bar == 0 || bar == 2 || bar == 5) ? 225 : 30;
            } else {
                /* Smooth multi-frequency diagonal chroma sweep + moving geometric box */
                r = (uint8_t)(40u + ((mx * 3u + my) & 0xBFu));
                g = (uint8_t)(30u + ((mx + my * 4u) & 0xBFu));
                b = (uint8_t)(50u + (((mx ^ my) * 5u) & 0x9Fu));

                uint16_t bx = (uint16_t)(16u + ((frame_idx * 9u) % 48u));
                uint16_t by = (uint16_t)(24u + ((frame_idx * 5u) % 24u));
                if (x >= bx && x < bx + 18u && y >= by && y < by + 16u) {
                    r = 235; g = 180; b = 45;
                }
            }
            rgb[idx + 0] = r;
            rgb[idx + 1] = g;
            rgb[idx + 2] = b;
        }
    }
}

static uint64_t compute_sse(const uint8_t* a, const uint8_t* b, size_t n) {
    uint64_t sse = 0;
    for (size_t i = 0; i < n; i++) {
        int32_t d = (int32_t)a[i] - (int32_t)b[i];
        sse += (uint64_t)(d * d);
    }
    return sse;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint8_t* src_rgb = (uint8_t*)glorp_malloc(FRAME_RGB_BYTES);
    uint8_t* dec_rgb = (uint8_t*)glorp_malloc(FRAME_RGB_BYTES);
    uint8_t* jpeg_buf = (uint8_t*)glorp_malloc(JPEG_BUF_CAP);
    XXH64_state_t* xxh = XXH64_createState();
    XXH64_reset(xxh, 0x4D4A5047ULL);

    uint64_t sse_q75_420 = 0;
    uint64_t sse_q90_420 = 0;
    uint64_t sse_q80_422 = 0;

    for (uint32_t f = 0; f < 6; f++) {
        synthesize_camera_frame(src_rgb, f);

        const MjpegEncodeParams cfgs[3] = {
            { FRAME_W, FRAME_H, MJPEG_420, 75 },
            { FRAME_W, FRAME_H, MJPEG_420, 90 },
            { FRAME_W, FRAME_H, MJPEG_422, 80 }
        };

        for (int m = 0; m < 3; m++) {
            size_t jlen = mjpeg_encode_rgb24(src_rgb, &cfgs[m], jpeg_buf, JPEG_BUF_CAP);
            if (jlen < 100 || jpeg_buf[0] != 0xFF || jpeg_buf[1] != 0xD8 ||
                jpeg_buf[jlen - 2] != 0xFF || jpeg_buf[jlen - 1] != 0xD9) {
                __builtin_trap();
            }

            uint16_t dw = 0, dh = 0;
            MjpegSubsampling dsub = MJPEG_420;
            int rc = mjpeg_decode_rgb24(jpeg_buf, jlen, dec_rgb, FRAME_RGB_BYTES, &dw, &dh, &dsub);
            if (rc != 0 || dw != FRAME_W || dh != FRAME_H || dsub != cfgs[m].subsampling) {
                __builtin_trap();
            }

            uint64_t sse = compute_sse(src_rgb, dec_rgb, FRAME_RGB_BYTES);
            if (m == 0) sse_q75_420 += sse;
            else if (m == 1) sse_q90_420 += sse;
            else sse_q80_422 += sse;

            uint32_t jlen32 = (uint32_t)jlen;
            XXH64_update(xxh, &jlen32, sizeof(jlen32));
            XXH64_update(xxh, jpeg_buf, jlen);
            XXH64_update(xxh, dec_rgb, FRAME_RGB_BYTES);
        }
    }

    /* Quality invariants: higher quality and 4:2:2 chroma subsampling must produce
       lower distortion than Q=75 4:2:0, and average MSE must stay bounded. */
    if (sse_q90_420 >= sse_q75_420) __builtin_trap();
    if (sse_q80_422 >= sse_q75_420) __builtin_trap();
    if ((sse_q80_422 / (6u * FRAME_RGB_BYTES)) > 260u) __builtin_trap();

    uint64_t digest = XXH64_digest(xxh);
    XXH64_freeState(xxh);
    glorp_free(jpeg_buf);
    glorp_free(dec_rgb);
    glorp_free(src_rgb);
    return digest;
}
