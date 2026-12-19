module types;

enum int FRAME_W = 192;
enum int FRAME_H = 128;
enum int CHROMA_W = FRAME_W / 2;       // 4:2:2 horizontal subsampling (96)
enum int CHROMA_H = FRAME_H;           // 128
enum int MB_COLS = FRAME_W / 16;       // 12 macroblocks wide
enum int MB_ROWS = FRAME_H / 16;       // 8 macroblocks high
enum int SLICE_MBS = 4;                // 4 macroblocks per independent ProRes slice
enum int SLICES_PER_ROW = MB_COLS / SLICE_MBS; // 3 slices per MB row
enum int NUM_SLICES = SLICES_PER_ROW * MB_ROWS; // 24 slices per frame
enum int NUM_FRAMES = 4;
enum int MAX_SLICE_BYTES = 4096;

struct ProResPlane {
    short[FRAME_W * FRAME_H] y;
    short[CHROMA_W * CHROMA_H] cb;
    short[CHROMA_W * CHROMA_H] cr;
}

struct SliceEntry {
    int mb_x;
    int mb_y;
    int mb_count;
    int qscale;
    int byte_size;
    ulong mm_slot;
}

struct CodecStats {
    ulong total_encoded_bytes;
    ulong total_slices;
    double y_mse_sum;
    double c_mse_sum;
}

extern(C) {
    void glorp_heap_reset();
    void* glorp_malloc(size_t size);
    ulong XXH64(const(void)* input, size_t length, ulong seed);

    void prores_mm_reset();
    void prores_mm_write_slice(ulong slot, const(void)* src_ptr, ulong nbytes);
    void prores_mm_read_slice(ulong slot, void* dst_ptr, ulong nbytes);
    ulong prores_mm_total_bytes();

    void prores_fdct8x8_simd(const(short)* src_10bit, int stride,
                              int* coeff_out, const(float)* dct_basis);
    void prores_idct8x8_simd(const(int)* coeff_in, short* dst_10bit,
                             int stride, const(float)* idct_basis);

    double sin(double x);
    double cos(double x);
    double sqrt(double x);
}
