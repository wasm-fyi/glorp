module pipeline_types;

@nogc nothrow:

enum int IMG_W = 192;
enum int IMG_H = 192;
enum int IMG_PIX = IMG_W * IMG_H;

enum int TILE_SIZE = 32;
enum int HALO = 2;
enum int INPUT_TILE_W = TILE_SIZE + 2 * HALO;   /* 36 */
enum int SHARP_PAD = 1;
enum int SHARP_TILE_W = TILE_SIZE + 2 * SHARP_PAD; /* 34 (for bilinear border) */
enum int RING_SLOTS = 8;

extern(C) {
    float sinf(float x);
    float cosf(float x);
    float expf(float x);
    void glorp_heap_reset();
    ulong XXH64(const(void)* input, size_t length, ulong seed);

    void halide_blur5_row_simd(const(float)* src, float* dst, int width);
    void halide_blur5_vert_sharpen_simd(
        const(float)* r_m2, const(float)* r_m1, const(float)* r_0,
        const(float)* r_p1, const(float)* r_p2,
        const(float)* orig_row, float* sharp_out, int width, float gain
    );
}

struct ImageRgb {
    float[IMG_PIX] r = 0.0f;
    float[IMG_PIX] g = 0.0f;
    float[IMG_PIX] b = 0.0f;
}

/* Scratch buffer for a single producer tile: 38x38 input -> 34x34 blurred/sharpened */
enum int PROD_W = SHARP_TILE_W + 2 * HALO; /* 38 */

struct ProducerScratch {
    float[PROD_W * PROD_W] in_tile = 0.0f;
    float[PROD_W * PROD_W] blur_h  = 0.0f;
}
