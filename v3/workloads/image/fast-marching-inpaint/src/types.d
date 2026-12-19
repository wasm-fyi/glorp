module types;

import ldc.intrinsics;

@nogc nothrow:

enum int IMG_W = 96;
enum int IMG_H = 96;
enum int IMG_PIX = IMG_W * IMG_H;

enum ubyte FMM_KNOWN  = 0;
enum ubyte FMM_BAND   = 1;
enum ubyte FMM_INSIDE = 2;

float sqrtf(float x) { return llvm_sqrt(x); }
float fabsf(float x) { return llvm_fabs(x); }

extern(C) {
    float sinf(float x);
    float cosf(float x);
    void glorp_heap_reset();
    ulong XXH64(const(void)* input, size_t length, ulong seed);
}

struct InpaintGrid {
    float[IMG_PIX] r = 0.0f;
    float[IMG_PIX] g = 0.0f;
    float[IMG_PIX] b = 0.0f;
    float[IMG_PIX] gt_r = 0.0f;
    float[IMG_PIX] gt_g = 0.0f;
    float[IMG_PIX] gt_b = 0.0f;
    ubyte[IMG_PIX] mask = 0;
    ubyte[IMG_PIX] flag = 0;
    float[IMG_PIX] dist = 0.0f;
    float[IMG_PIX] jxx = 0.0f;
    float[IMG_PIX] jxy = 0.0f;
    float[IMG_PIX] jyy = 0.0f;
    int[IMG_PIX] heap_pos = 0;
}
