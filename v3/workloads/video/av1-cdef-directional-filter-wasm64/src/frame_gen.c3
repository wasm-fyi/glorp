module frame_gen;

const int W = 128;
const int H = 128;
const int PAD = 2;
const int STRIDE = W + 2 * PAD; // 132
const int BUF_SIZE = STRIDE * (H + 2 * PAD);

const int CDEF_VERY_LARGE = 30000;

short[BUF_SIZE] src_buf;
short[BUF_SIZE] dst_buf;
short[BUF_SIZE] clean_ref;

fn int abs_i(int x) @inline {
    return x < 0 ? -x : x;
}

fn int clamp_u8(int x) @inline {
    if (x < 0) return 0;
    if (x > 255) return 255;
    return x;
}

fn ulong fnv1a_init() @inline {
    return 14695981039346656037UL;
}

fn ulong fnv1a_u64(ulong h, ulong v) @inline {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}

fn void generate_ringing_frame() {
    // Fill padded border with CDEF_VERY_LARGE (ignored by constrain())
    for (int i = 0; i < BUF_SIZE; i++) {
        src_buf[i] = CDEF_VERY_LARGE;
        dst_buf[i] = 0;
        clean_ref[i] = 128;
    }

    for (int y = 0; y < H; y++) {
        for (int x = 0; x < W; x++) {
            int val = 48;

            // Quadrant 0: diagonal 45-deg and 27-deg stripes
            if (x < 64 && y < 64) {
                int d1 = x - y;
                int d2 = x - 2 * y;
                if (abs_i(d1) < 10) {
                    val = 210;
                } else if (abs_i(d2 + 40) < 6) {
                    val = 180;
                } else {
                    val = 42 + ((x + y) >> 2);
                }
            } else if (x >= 64 && y < 64) {
                // Quadrant 1: 135-deg & 117-deg sharp edges
                int lx = x - 64;
                int d = (lx + y) - 64;
                val = d > 0 ? 220 : 38;
                if (abs_i(2 * lx - y - 20) < 5) val = 140;
            } else if (x < 64 && y >= 64) {
                // Quadrant 2: concentric circle + horizontal/vertical box
                int dx = x - 32;
                int dy = y - 96;
                int r2 = dx * dx + dy * dy;
                val = (r2 < 360) ? 205 : 52;
                if (x > 10 && x < 20 && y > 72 && y < 116) val = 190;
            } else {
                // Quadrant 3: 63-deg & 153-deg wedges + smooth ramp
                int lx = x - 64;
                int ly = y - 64;
                val = ((2 * ly - lx) > 16) ? 195 : 60;
                if (abs_i(lx + 2 * ly - 96) < 4) val = 235;
            }

            int idx = (y + PAD) * STRIDE + (x + PAD);
            clean_ref[idx] = (short)val;

            // Add deterministic DCT-like mosquito ringing around 8x8 block boundaries & edges
            int bx = x & 7;
            int by = y & 7;
            int ring = ((bx == 1 || bx == 6) ? 10 : -4) + ((by == 2 || by == 5) ? -8 : 3);
            if (((x ^ y) & 1) != 0) ring = -ring;
            // Modulate with deterministic hash noise
            uint h = (uint)(x * 73856093 ^ y * 19349663);
            h ^= h >> 13;
            h *= 1274126177U;
            int grain = (int)((h >> 24) & 15U) - 7;

            src_buf[idx] = (short)clamp_u8(val + ring + grain);
        }
    }
}
