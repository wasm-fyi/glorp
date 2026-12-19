module types;

enum size_t SEQ_LEN = 40;
enum size_t IN_DIM = 48;
enum size_t HIDDEN_DIM = 48;
enum size_t BI_DIM = HIDDEN_DIM * 2;
enum size_t NUM_SEQS = 4;

struct GruDirWeights {
    size_t in_dim;
    float[HIDDEN_DIM * BI_DIM] w_z;
    float[HIDDEN_DIM * BI_DIM] w_r;
    float[HIDDEN_DIM * BI_DIM] w_h;
    float[HIDDEN_DIM * HIDDEN_DIM] u_z;
    float[HIDDEN_DIM * HIDDEN_DIM] u_r;
    float[HIDDEN_DIM * HIDDEN_DIM] u_h;
    float[HIDDEN_DIM] b_z;
    float[HIDDEN_DIM] b_r;
    float[HIDDEN_DIM] b_h;
}

struct GruWorkspace {
    float[SEQ_LEN * BI_DIM] seq_buf_a;
    float[SEQ_LEN * BI_DIM] seq_buf_b;
    float[SEQ_LEN * HIDDEN_DIM] fwd_states;
    float[SEQ_LEN * HIDDEN_DIM] bwd_states;
    float[HIDDEN_DIM] h_cur;
    float[HIDDEN_DIM] z_gate;
    float[HIDDEN_DIM] r_gate;
    float[HIDDEN_DIM] h_cand;
    float[HIDDEN_DIM] r_h_tmp;
    float[BI_DIM] pooled_out;
    GruDirWeights l1_fwd;
    GruDirWeights l1_bwd;
    GruDirWeights l2_fwd;
    GruDirWeights l2_bwd;
}
