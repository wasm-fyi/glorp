#ifndef LPC_FORMANT_H
#define LPC_FORMANT_H

#include <stdint.h>

#define SAMPLE_RATE_HZ 10000.0
#define LPC_ORDER      12
#define FRAME_LEN      320
#define HOP_LEN        160
#define NUM_FRAMES     64
#define TRACK_LEN      ((NUM_FRAMES - 1) * HOP_LEN + FRAME_LEN)
#define MAX_FORMANTS   4

typedef struct {
    double re;
    double im;
} cpx_t;

typedef struct {
    double freq_hz;
    double bw_hz;
    double radius;
} formant_pole_t;

typedef struct {
    int32_t dk_iters;
    int32_t num_poles;
    double  f_hz[MAX_FORMANTS];
    double  b_hz[MAX_FORMANTS];
} frame_formants_t;

/* lpc_levinson.c */
void lpc_compute_frame(const double *pcm, int32_t len, double *a_out, double *err_out);

/* durand_kerner.c */
int32_t durand_kerner_solve(const double *a_poly, int32_t order, cpx_t *roots_out, int32_t max_iters);
void extract_sorted_formants(const cpx_t *roots, int32_t order, frame_formants_t *out);

/* formant_mem.wat (multi-memory + extended-const) */
void fmt_mem_reset(void);
void fmt_mem_store_frame(int32_t frame_idx, const float *f_hz, const float *b_hz);
int32_t fmt_mem_classify_vowel(int32_t frame_idx);
uint64_t fmt_mem_digest(int32_t num_frames);

#endif
