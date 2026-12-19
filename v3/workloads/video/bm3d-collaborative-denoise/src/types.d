module types;

extern (C) @nogc nothrow:

// Video sequence dimensions (3-frame spatio-temporal V-BM3D)
enum size_t NUM_FRAMES = 3;
enum size_t WIDTH = 64;
enum size_t HEIGHT = 64;
enum size_t FRAME_PIXELS = WIDTH * HEIGHT;
enum size_t TOTAL_PIXELS = NUM_FRAMES * FRAME_PIXELS;

// Patch & 3D group parameters (classic BM3D 8x8 patches, up to 16-deep stacks)
enum size_t BLOCK_SIZE = 8;
enum size_t BLOCK_PIXELS = BLOCK_SIZE * BLOCK_SIZE; // 64
enum size_t MAX_GROUP_S1 = 16; // Stage 1 max stack depth (power of 2)
enum size_t MAX_GROUP_S2 = 16; // Stage 2 max stack depth (power of 2)

// Reference patch stride and spatio-temporal search window
enum size_t STEP_S1 = 3;
enum size_t STEP_S2 = 3;
enum int SEARCH_RADIUS_SAME = 8;
enum int SEARCH_RADIUS_ADJ = 4;
enum int SEARCH_STRIDE = 2;

// Noise model and BM3D shrinkage thresholds
enum float NOISE_SIGMA = 22.0f;
enum float SIGMA_SQ = NOISE_SIGMA * NOISE_SIGMA;
enum float LAMBDA_2D = 2.0f;     // Pre-filtering threshold for Stage 1 transform-domain distance
enum float LAMBDA_3D = 2.7f;     // Stage 1 3D Haar hard-threshold factor
enum float TAU_MATCH_S1 = 2500.0f; // Max squared patch distance (per-pixel avg * 64) Stage 1
enum float TAU_MATCH_S2 = 400.0f;  // Tighter threshold on Stage 2 Basic Estimate

// Orthonormal Haar normalization factor: 1 / sqrt(2)
enum float INV_SQRT2 = 0.7071067811865475244f;

// Precomputed 2D 8x8 Kaiser window (beta = 2.0, normalized to [0..1])
immutable float[BLOCK_PIXELS] KAISER_8X8 = [
    0.1924f, 0.2989f, 0.3846f, 0.4325f, 0.4325f, 0.3846f, 0.2989f, 0.1924f,
    0.2989f, 0.4642f, 0.5974f, 0.6717f, 0.6717f, 0.5974f, 0.4642f, 0.2989f,
    0.3846f, 0.5974f, 0.7688f, 0.8644f, 0.8644f, 0.7688f, 0.5974f, 0.3846f,
    0.4325f, 0.6717f, 0.8644f, 0.9718f, 0.9718f, 0.8644f, 0.6717f, 0.4325f,
    0.4325f, 0.6717f, 0.8644f, 0.9718f, 0.9718f, 0.8644f, 0.6717f, 0.4325f,
    0.3846f, 0.5974f, 0.7688f, 0.8644f, 0.8644f, 0.7688f, 0.5974f, 0.3846f,
    0.2989f, 0.4642f, 0.5974f, 0.6717f, 0.6717f, 0.5974f, 0.4642f, 0.2989f,
    0.1924f, 0.2989f, 0.3846f, 0.4325f, 0.4325f, 0.3846f, 0.2989f, 0.1924f,
];

struct MatchEntry {
    uint frame;
    ushort x;
    ushort y;
    float dist;
}

struct VideoWorkspace {
    // 64-bit addressed frame buffers (3 x 64 x 64)
    float[TOTAL_PIXELS] clean = 0.0f;
    float[TOTAL_PIXELS] noisy = 0.0f;
    float[TOTAL_PIXELS] basic = 0.0f;
    float[TOTAL_PIXELS] finalImg = 0.0f;

    // Aggregation accumulators (numerator and Kaiser weight denominator)
    float[TOTAL_PIXELS] accNum = 0.0f;
    float[TOTAL_PIXELS] accDen = 0.0f;

    // Precomputed 2D Haar transform cache for all (NUM_FRAMES * 57 * 57) patches
    // (64 - 8 + 1 = 57 positions per axis -> 3 * 3249 = 9747 patches * 64 floats = ~2.49 MB in memory64)
    enum size_t PATCH_GRID = WIDTH - BLOCK_SIZE + 1; // 57
    enum size_t PATCHES_PER_FRAME = PATCH_GRID * PATCH_GRID; // 3249
    enum size_t TOTAL_PATCHES = NUM_FRAMES * PATCHES_PER_FRAME;

    float[TOTAL_PATCHES * BLOCK_PIXELS] haar2dCache = 0.0f;
    float[TOTAL_PATCHES * BLOCK_PIXELS] haar2dThreshCache = 0.0f;

    // 3D collaborative group stacks (up to 16 patches x 64 coefficients)
    float[MAX_GROUP_S1 * BLOCK_PIXELS] groupStackA = 0.0f;
    float[MAX_GROUP_S2 * BLOCK_PIXELS] groupStackB = 0.0f;

    // Current block-matching candidate list
    MatchEntry[MAX_GROUP_S1] matches;
}

// Single static memory64 BSS arena (~5.3 MB in wasm64 linear memory, zero-initialized in BSS)
__gshared VideoWorkspace gWork = void;

extern (C) float glorp_sqrtf(float x) @nogc nothrow;
extern (C) float glorp_fabsf(float x) @nogc nothrow;

pragma(inline, true)
size_t pixelIndex(size_t f, size_t y, size_t x) @nogc nothrow {
    return (f * FRAME_PIXELS) + (y * WIDTH) + x;
}

pragma(inline, true)
size_t patchCacheOffset(size_t f, size_t y, size_t x) @nogc nothrow {
    return ((f * VideoWorkspace.PATCHES_PER_FRAME) + (y * VideoWorkspace.PATCH_GRID) + x) * BLOCK_PIXELS;
}

pragma(inline, true)
float clampPixel(float v) @nogc nothrow {
    if (v < 0.0f) return 0.0f;
    if (v > 255.0f) return 255.0f;
    return v;
}

pragma(inline, true)
size_t floorPow2(size_t n) @nogc nothrow {
    if (n >= 16) return 16;
    if (n >= 8) return 8;
    if (n >= 4) return 4;
    if (n >= 2) return 2;
    return 1;
}
