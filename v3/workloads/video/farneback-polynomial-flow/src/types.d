module types;

nothrow @nogc:

enum int BASE_W = 96;
enum int BASE_H = 96;
enum int NUM_LEVELS = 5;
enum int POLY_N = 5;       // 11x11 polynomial expansion support [-5..5]
enum int WIN_SIZE = 9;     // 9x9 tensor smoothing window
enum int TOTAL_PYR_PIX = (96 * 96) + (48 * 48) + (24 * 24) + (12 * 12) + (6 * 6); // 12276

struct PyramidLevel {
    int w;
    int h;
    int offset;
}

// 5 quadratic polynomial coefficients per pixel (constant c cancels out):
//   [0]=bx, [1]=by, [2]=axx, [3]=ayy, [4]=axy
struct FarnebackWorkspace {
    float[TOTAL_PYR_PIX] pyr0 = 0.0f;
    float[TOTAL_PYR_PIX] pyr1 = 0.0f;

    float[TOTAL_PYR_PIX * 5] poly0 = 0.0f;
    float[TOTAL_PYR_PIX * 5] poly1 = 0.0f;

    float[BASE_W * BASE_H] u = 0.0f;
    float[BASE_W * BASE_H] v = 0.0f;
    float[BASE_W * BASE_H] uPrev = 0.0f;
    float[BASE_W * BASE_H] vPrev = 0.0f;

    // 5 tensor channels: gxx, gxy, gyy, hx, hy + separable scratch
    float[BASE_W * BASE_H * 5] M = 0.0f;
    float[BASE_W * BASE_H * 5] Mtmp = 0.0f;

    // Separable polynomial expansion & pyramid downsample scratch for up to BASE_W x BASE_H
    float[BASE_W * BASE_H * 6] polyTmp = 0.0f;
    float[BASE_W * BASE_H] pyrHoriz = 0.0f;
    int[BASE_W * BASE_H] qFlow = 0;
}

__gshared FarnebackWorkspace gFb;

immutable PyramidLevel[NUM_LEVELS] PYR_LEVELS = [
    PyramidLevel(96, 96, 0),
    PyramidLevel(48, 48, 9216),
    PyramidLevel(24, 24, 11520),
    PyramidLevel(12, 12, 12096),
    PyramidLevel(6,  6,  12240),
];
