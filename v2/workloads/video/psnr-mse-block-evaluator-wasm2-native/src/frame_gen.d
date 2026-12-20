module frame_gen;

extern(C) @nogc nothrow:

enum uint W8 = 256;
enum uint H8 = 144;
enum uint Y8_STRIDE = 272; // padded stride != width
enum uint UV8_STRIDE = 144;

enum uint W10 = 128;
enum uint H10 = 96;
enum uint Y10_STRIDE = 144;
enum uint UV10_STRIDE = 72;

__gshared ubyte[Y8_STRIDE * H8] g_ref8_y;
__gshared ubyte[UV8_STRIDE * (H8 / 2)] g_ref8_u;
__gshared ubyte[UV8_STRIDE * (H8 / 2)] g_ref8_v;

__gshared ubyte[Y8_STRIDE * H8] g_dist8_y;
__gshared ubyte[UV8_STRIDE * (H8 / 2)] g_dist8_u;
__gshared ubyte[UV8_STRIDE * (H8 / 2)] g_dist8_v;

__gshared ushort[Y10_STRIDE * H10] g_ref10_y;
__gshared ushort[UV10_STRIDE * (H10 / 2)] g_ref10_u;
__gshared ushort[UV10_STRIDE * (H10 / 2)] g_ref10_v;

__gshared ushort[Y10_STRIDE * H10] g_dist10_y;
__gshared ushort[UV10_STRIDE * (H10 / 2)] g_dist10_u;
__gshared ushort[UV10_STRIDE * (H10 / 2)] g_dist10_v;

private ubyte clamp_u8(int v) {
    if (v < 0) return 0;
    if (v > 255) return 255;
    return cast(ubyte)v;
}

private ushort clamp_u10(int v) {
    if (v < 0) return 0;
    if (v > 1023) return 1023;
    return cast(ushort)v;
}

void generate_frame_8bit(uint frame_idx, uint bad_bx, uint bad_by) {
    for (uint y = 0; y < H8; y++) {
        for (uint x = 0; x < W8; x++) {
            uint v = 24 + (((x * 3 + y * 5 + frame_idx * 17) & 0xBF));
            g_ref8_y[y * Y8_STRIDE + x] = cast(ubyte)v;

            int err = ((cast(int)((x ^ y ^ frame_idx) & 7)) - 3);
            if ((x >> 4) == bad_bx && (y >> 4) == bad_by) {
                err += 26; // localized motion/quantization burst
            }
            g_dist8_y[y * Y8_STRIDE + x] = clamp_u8(cast(int)v + err);
        }
    }
    for (uint y = 0; y < H8 / 2; y++) {
        for (uint x = 0; x < W8 / 2; x++) {
            uint uval = 80 + ((x * 2 + y + frame_idx * 7) & 0x5F);
            uint vval = 92 + ((x + y * 3 + frame_idx * 11) & 0x5F);
            g_ref8_u[y * UV8_STRIDE + x] = cast(ubyte)uval;
            g_ref8_v[y * UV8_STRIDE + x] = cast(ubyte)vval;

            int eu = cast(int)((x + y + frame_idx) & 3) - 1;
            int ev = cast(int)(((x * 3) ^ y) & 3) - 2;
            g_dist8_u[y * UV8_STRIDE + x] = clamp_u8(cast(int)uval + eu);
            g_dist8_v[y * UV8_STRIDE + x] = clamp_u8(cast(int)vval + ev);
        }
    }
}

void generate_frame_10bit(uint frame_idx) {
    for (uint y = 0; y < H10; y++) {
        for (uint x = 0; x < W10; x++) {
            uint v = 64 + (((x * 11 + y * 7 + frame_idx * 29) & 0x37F));
            g_ref10_y[y * Y10_STRIDE + x] = cast(ushort)v;
            int err = cast(int)((x + y * 2 + frame_idx) & 15) - 7;
            g_dist10_y[y * Y10_STRIDE + x] = clamp_u10(cast(int)v + err);
        }
    }
    for (uint y = 0; y < H10 / 2; y++) {
        for (uint x = 0; x < W10 / 2; x++) {
            uint uval = 300 + ((x * 5 + y * 3 + frame_idx * 13) & 0x1FF);
            uint vval = 320 + ((x * 3 + y * 7 + frame_idx * 19) & 0x1FF);
            g_ref10_u[y * UV10_STRIDE + x] = cast(ushort)uval;
            g_ref10_v[y * UV10_STRIDE + x] = cast(ushort)vval;
            int eu = cast(int)((x ^ y ^ frame_idx) & 7) - 3;
            int ev = cast(int)(((x * 2) ^ (y + frame_idx)) & 7) - 4;
            g_dist10_u[y * UV10_STRIDE + x] = clamp_u10(cast(int)uval + eu);
            g_dist10_v[y * UV10_STRIDE + x] = clamp_u10(cast(int)vval + ev);
        }
    }
}
