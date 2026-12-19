module main;

import types;
import gru_cell;
import bigru_scan;

extern (C) {
    void* memset(void* dst, int c, size_t n);
    float rt_sinf(float x);
    void gru_mm_reset();
    void gru_mm_store_seq(ulong slot, const(void)* src_ptr, ulong nbytes);
    void gru_mm_load_seq(ulong slot, void* dst_ptr, ulong nbytes);
}

private __gshared GruWorkspace g_ws;

private ulong fnvMix64(ulong h, ulong v) {
    h ^= v;
    return h * 1099511628211UL;
}

private void synthSequenceEmbeddings(float* seq_in, size_t seq_idx) {
    ulong rng = 0x5EC0E4CE111UL + cast(ulong)seq_idx * 0x9E3779B97F4A7C15UL;
    for (size_t t = 0; t < SEQ_LEN; t++) {
        for (size_t d = 0; d < IN_DIM; d++) {
            rng += 0x9E3779B97F4A7C15UL;
            ulong z = rng;
            z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
            z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
            z ^= (z >> 31);
            float noise = (cast(float)(z & 0xFFFFUL) / 65535.0f - 0.5f) * 0.45f;
            float wave = 0.65f * rt_sinf(0.21f * cast(float)(t + 1) + 0.17f * cast(float)(d + 1 + seq_idx * 3));
            seq_in[t * IN_DIM + d] = wave + noise;
        }
    }
}

extern (C) export ulong benchmark() {
    memset(&g_ws, 0, GruWorkspace.sizeof);
    gru_mm_reset();

    initDirWeights(g_ws.l1_fwd, IN_DIM, 0x1111222233334444UL);
    initDirWeights(g_ws.l1_bwd, IN_DIM, 0x5555666677778888UL);
    initDirWeights(g_ws.l2_fwd, BI_DIM, 0x9999AAAABBBBCCCCUL);
    initDirWeights(g_ws.l2_bwd, BI_DIM, 0xDDDDEEEEFFFF0001UL);

    ulong digest = 14695981039346656037UL;

    for (size_t s = 0; s < NUM_SEQS; s++) {
        synthSequenceEmbeddings(g_ws.seq_buf_a.ptr, s);

        // Layer 1 BiGRU: IN_DIM -> BI_DIM
        runBiGruLayer(g_ws.l1_fwd, g_ws.l1_bwd,
                      g_ws.seq_buf_a.ptr, g_ws.seq_buf_b.ptr, IN_DIM, g_ws);

        // Archive Layer 1 hidden states into secondary memory
        gru_mm_store_seq(cast(ulong)s, g_ws.seq_buf_b.ptr, cast(ulong)(SEQ_LEN * BI_DIM * float.sizeof));

        // Layer 2 BiGRU: BI_DIM -> BI_DIM
        runBiGruLayer(g_ws.l2_fwd, g_ws.l2_bwd,
                      g_ws.seq_buf_b.ptr, g_ws.seq_buf_a.ptr, BI_DIM, g_ws);

        // Reload Layer 1 states and add residual connection
        gru_mm_load_seq(cast(ulong)s, g_ws.seq_buf_b.ptr, cast(ulong)(SEQ_LEN * BI_DIM * float.sizeof));
        for (size_t i = 0; i < SEQ_LEN * BI_DIM; i++) {
            g_ws.seq_buf_a[i] = g_ws.seq_buf_a[i] + 0.5f * g_ws.seq_buf_b[i];
        }

        attentionPoolSequence(g_ws.seq_buf_a.ptr, g_ws.pooled_out.ptr);

        for (size_t d = 0; d < BI_DIM; d++) {
            long q = cast(long)(g_ws.pooled_out[d] * 100000.0f);
            digest = fnvMix64(digest, cast(ulong)q);
        }
        for (size_t t = 0; t < SEQ_LEN; t += 4) {
            long q = cast(long)(g_ws.seq_buf_a[t * BI_DIM + (t % BI_DIM)] * 10000.0f);
            digest = fnvMix64(digest, cast(ulong)q);
        }
    }

    return digest;
}
