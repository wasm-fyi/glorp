module types;

enum size_t NUM_CLASSES = 10;
enum size_t FEAT_DIM = 64;
enum size_t N_TRAIN = 360;
enum size_t N_TEST = 160;
enum size_t EPOCHS = 4;

extern (C) {
    void* memset(void* dst, int c, size_t n);
    ulong rt_xxh64(const(void)* data, size_t len, ulong seed);
    float rt_sqrtf(float x);
    long rt_llroundf(float x);
    float rt_sinf(float x);
    float rt_dot_f32(const(float)* a, const(float)* b, size_t n);
    void rt_axpy_f32(float* dst, const(float)* src, float alpha, size_t n);
    void pa_mm_reset();
    void pa_mm_store_weights(ulong slot, const(void)* src_ptr, ulong nbytes);
    void pa_mm_load_weights(ulong slot, void* dst_ptr, ulong nbytes);
}

struct LearnerWorkspace {
    float[N_TRAIN * FEAT_DIM] train_x;
    uint[N_TRAIN] train_y;
    float[N_TEST * FEAT_DIM] test_x;
    uint[N_TEST] test_y;

    float[NUM_CLASSES * FEAT_DIM] w_primal;
    float[NUM_CLASSES * FEAT_DIM] w_accum;
    float[NUM_CLASSES * FEAT_DIM] w_avg;
    float[NUM_CLASSES * FEAT_DIM] w_snapshot;
    ulong[NUM_CLASSES] last_step;

    int[NUM_CLASSES * FEAT_DIM] q_weights;
}
