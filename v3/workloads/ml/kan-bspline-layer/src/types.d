module types;

enum size_t BATCH_SIZE = 48;
enum size_t SPLINE_ORDER = 3;
enum size_t COARSE_G = 8;
enum size_t FINE_G = 14;
enum size_t MAX_G = FINE_G;
enum size_t COARSE_BASIS = COARSE_G + SPLINE_ORDER; // 11
enum size_t FINE_BASIS = FINE_G + SPLINE_ORDER;     // 17
enum size_t MAX_BASIS = FINE_BASIS;
enum size_t MAX_KNOTS = MAX_G + 2 * SPLINE_ORDER + 1; // 21

enum size_t L1_IN = 12;
enum size_t L1_OUT = 24;
enum size_t L2_IN = 24;
enum size_t L2_OUT = 16;
enum size_t L3_IN = 16;
enum size_t L3_OUT = 6;
enum size_t MAX_DIM = 24;

struct KanLayer {
    size_t in_dim;
    size_t out_dim;
    size_t grid_intervals;
    size_t num_basis;
    size_t num_knots;
    float[MAX_DIM * MAX_KNOTS] knots;                 // [in_dim, num_knots]
    float[MAX_DIM * MAX_DIM * MAX_BASIS] coeff;       // [out_dim, in_dim, num_basis]
    float[MAX_DIM * MAX_DIM] scale_base;              // [out_dim, in_dim]
    float[MAX_DIM * MAX_DIM] scale_spline;            // [out_dim, in_dim]
}

struct KanWorkspace {
    KanLayer l1;
    KanLayer l2;
    KanLayer l3;
    float[BATCH_SIZE * L1_IN] batch_in;
    float[BATCH_SIZE * MAX_DIM] act_a;
    float[BATCH_SIZE * MAX_DIM] act_b;
    float[BATCH_SIZE * MAX_DIM] act_c;
    // Scratch for B-spline basis evaluation and least-squares grid extension
    float[BATCH_SIZE * MAX_DIM * MAX_BASIS] basis_cache;
    float[MAX_BASIS * MAX_BASIS] ata;
    float[MAX_BASIS] atb;
    float[MAX_BASIS] ls_sol;
    float[BATCH_SIZE] col_vals;
    float[FINE_KNOTS_SCRATCH] tmp_knots;
}

enum size_t FINE_KNOTS_SCRATCH = MAX_KNOTS;
