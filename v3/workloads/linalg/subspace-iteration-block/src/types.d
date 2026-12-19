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

    ulong XXH64(const void* input, size_t length, ulong seed);
}

ulong splitmix64(ref ulong state) {
    ulong z = (state += 0x9e3779b97f4a7c15UL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

long quantize64(double v, double scale) {
    double x = v * scale;
    if (x >= 2.0e9) return 2000000000L;
    if (x <= -2.0e9) return -2000000000L;
    return cast(long)x;
}

struct SubspaceResult {
    int n;
    int m;
    int iters;
    double* evals;      /* m Ritz values sorted descending */
    double* Q;          /* n x m column-major Ritz vectors */
    double max_res_err;
    double ortho_err;
}
