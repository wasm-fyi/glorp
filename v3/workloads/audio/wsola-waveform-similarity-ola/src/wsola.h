#ifndef WSOLA_H
#define WSOLA_H

#include <stdint.h>
#include <stddef.h>

typedef struct {
    const float *in_buf;
    int32_t in_len;
    float *out_buf;
    int32_t out_cap;
    const float *hann_win;
    int32_t win_len;
    int32_t synth_hop;
    int32_t search_rad;
    float alpha;
    int32_t frame_idx;
    int32_t prev_src_pos;
    int32_t out_pos;
    uint64_t splice_hash;
} WsolaState;

/* Implemented in wsola_exn_rt.wat via wasm-merge (try_table + tail-call + multivalue) */
int32_t wsola_guard_splice_exn(int32_t cand_pos, int32_t win_len, int32_t in_len);

void build_hann_window(float *win, int32_t len);
int32_t run_wsola(const float *in_buf, int32_t in_len, float *out_buf, int32_t out_cap,
                  float alpha, uint64_t *out_splice_hash);

#endif /* WSOLA_H */
