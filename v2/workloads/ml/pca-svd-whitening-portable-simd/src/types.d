module types;

enum size_t N_SAMPLES = 256;
enum size_t FEAT_DIM = 32;
enum size_t TOP_K = 12;

extern (C) {
    void* memset(void* dst, int c, size_t n);
    ulong rt_xxh64(const(void)* data, size_t len, ulong seed);
    double rt_sqrt(double x);
    double rt_fabs(double x);
    long rt_llround(double x);
    double rt_sin(double x);
    double rt_cos(double x);
    double rt_dot_f64(const(double)* a, const(double)* b, size_t n);
    void rt_jacobi_rotate_cols(double* v, size_t dim, size_t p, size_t q, double c, double s);
}

struct PcaWorkspace {
    double[N_SAMPLES * FEAT_DIM] raw_x;
    double[N_SAMPLES * FEAT_DIM] centered_x;
    double[FEAT_DIM] mean;
    double[FEAT_DIM * FEAT_DIM] cov;
    double[FEAT_DIM * FEAT_DIM] eigvecs;   // columns are eigenvectors [FEAT_DIM x FEAT_DIM]
    double[FEAT_DIM * FEAT_DIM] eigvecs_t; // rows are eigenvectors
    double[FEAT_DIM] eigvals;
    double[FEAT_DIM] explained_var;
    double[N_SAMPLES * TOP_K] pca_proj;
    double[FEAT_DIM * FEAT_DIM] zca_mat;
    double[N_SAMPLES * FEAT_DIM] zca_out;
    double[FEAT_DIM * FEAT_DIM] post_cov;
    int[N_SAMPLES * FEAT_DIM] q_buf;
}
