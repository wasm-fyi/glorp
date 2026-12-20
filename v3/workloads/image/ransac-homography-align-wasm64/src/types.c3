module types;

const uint IMG_W = 128;
const uint IMG_H = 128;
const uint N_PIX = IMG_W * IMG_H;
const uint NUM_MATCHES = 180;
const uint NUM_INLIERS_GT = 116;

alias Vec4f = float[<4>];
alias Vec4i = int[<4>];

struct Point2f {
    float x;
    float y;
}

struct MatchPair {
    Point2f src;
    Point2f dst;
    uint is_gt_inlier;
}

struct Mat3 {
    double[9] m;
}

fn float fabs_f(float x) @inline {
    return x < 0.0f ? -x : x;
}

fn double fabs_d(double x) @inline {
    return x < 0.0 ? -x : x;
}

fn double sqrt_d(double x) {
    if (x <= 0.0) return 0.0;
    double y = x > 1.0 ? x * 0.5 : 1.0;
    for (int i = 0; i < 24; i++) {
        y = 0.5 * (y + x / y);
    }
    return y;
}

fn float sqrt_f(float x) {
    if (x <= 0.0f) return 0.0f;
    uint bits = *(uint*)&x;
    bits = (bits >> 1) + 0x1FC00000;
    float y = *(float*)&bits;
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    return y;
}

fn uint splitmix32(uint* state) @inline {
    *state += 0x9E3779B9u;
    uint z = *state;
    z = (z ^ (z >> 16)) * 0x85EBCA6Bu;
    z = (z ^ (z >> 13)) * 0xC2B2AE35u;
    return z ^ (z >> 16);
}

fn ulong fnv1a64_init() {
    return 14695981039346656037;
}

fn ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn ulong fnv1a64_bytes(ulong h, char* data, uint len) {
    for (uint i = 0; i < len; i++) {
        h ^= (ulong)data[i];
        h *= 1099511628211;
    }
    return h;
}
