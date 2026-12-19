module types;

extern (C) {
    void glorp_heap_reset();
    void* glorp_malloc(size_t size);
    void* glorp_calloc(size_t nmemb, size_t size);
    void glorp_free(void* ptr);

    double sqrt(double x);
    double fabs(double x);
    double sin(double x);
    double cos(double x);
    double exp(double x);

    struct blake3_hasher {
        uint[8] key;
        ulong[2] chunk_buf;
        ubyte[1800] opaque; /* large enough for blake3_hasher struct */
    }
}

/* Safe wrapper matching BLAKE3 C ABI without needing exact sizeof(blake3_hasher) */
extern (C) {
    void blake3_hasher_init(void* self);
    void blake3_hasher_update(void* self, const void* input, size_t input_len);
    void blake3_hasher_finalize(const void* self, ubyte* out_buf, size_t out_len);
}

struct CsrMatrix {
    int n;
    int nnz;
    int* row_ptr;
    int* col_idx;
    double* vals;
}

struct SubdomainBlock {
    int id;
    int color;
    int local_n;
    int* global_nodes;
    double* ras_weights; /* Restricted Additive Schwarz partition-of-unity weights */
    CsrMatrix local_csr;
    double* lu;          /* Dense local_n x local_n LU factors */
    int* piv;
    double* rhs_buf;
    double* sol_buf;
}

struct CoarseGrid {
    int n_fine;
    int n_coarse;
    double* P;       /* n_fine x n_coarse prolongation (column-major: col * n_fine + row) */
    double* lu_c;    /* n_coarse x n_coarse LU factors of A_c = P^T A P */
    int* piv_c;
    double* r_c;
    double* e_c;
}

long quantize64(double v, double scale) {
    double x = v * scale;
    if (x >= 2.0e9) return 2000000000L;
    if (x <= -2.0e9) return -2000000000L;
    return cast(long)x;
}
