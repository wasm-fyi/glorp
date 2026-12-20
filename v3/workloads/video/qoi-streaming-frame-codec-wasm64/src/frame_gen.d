module frame_gen;

extern(C) @nogc nothrow:

enum uint FRAME_W = 128;
enum uint FRAME_H = 96;
enum uint FRAME_RGBA_BYTES = FRAME_W * FRAME_H * 4;
enum uint QOI_BUF_CAP = FRAME_RGBA_BYTES + 4096;

__gshared ubyte[FRAME_RGBA_BYTES] g_src_rgba;
__gshared ubyte[FRAME_RGBA_BYTES] g_dec_rgba;
__gshared ubyte[QOI_BUF_CAP] g_qoi_buf;

void generate_qoi_test_frame(uint frame_idx) {
    for (uint y = 0; y < FRAME_H; y++) {
        for (uint x = 0; x < FRAME_W; x++) {
            size_t off = (cast(size_t)y * FRAME_W + x) * 4;
            ubyte r, g, b, a = 255;

            if (y < 24) {
                // Flat palette blocks -> exercises QOI_OP_RUN & QOI_OP_INDEX
                uint pal = ((x >> 4) + frame_idx) & 3;
                if (pal == 0) { r = 24; g = 32; b = 48; }
                else if (pal == 1) { r = 220; g = 180; b = 60; }
                else if (pal == 2) { r = 64; g = 175; b = 210; }
                else { r = 240; g = 240; b = 245; }
            } else if (y < 56) {
                // Smooth +1/-1 and medium luma-correlated gradients -> exercises QOI_OP_DIFF & QOI_OP_LUMA
                r = cast(ubyte)((40 + x + y + frame_idx * 13) & 0xFF);
                g = cast(ubyte)((60 + x + ((y * 2) & 0x7F) + frame_idx * 7) & 0xFF);
                b = cast(ubyte)((80 + x + ((y * 3) & 0x7F)) & 0xFF);
            } else {
                // High-contrast noisy edge & translucent overlay -> exercises QOI_OP_RGB & QOI_OP_RGBA
                uint v = (x * 73u + y * 139u + frame_idx * 41u) ^ ((x >> 1) * 29u);
                r = cast(ubyte)(v & 0xFF);
                g = cast(ubyte)((v >> 3) & 0xFF);
                b = cast(ubyte)((v >> 6) & 0xFF);
                if (x >= 20 && x < 108 && y >= 64 && y < 88) {
                    a = cast(ubyte)(128 + ((x + y + frame_idx * 17) & 0x7F));
                }
            }

            g_src_rgba[off + 0] = r;
            g_src_rgba[off + 1] = g;
            g_src_rgba[off + 2] = b;
            g_src_rgba[off + 3] = a;
        }
    }
}
