#ifndef LPC_VOCODER_H
#define LPC_VOCODER_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#define LPC_ORDER      12
#define VOC_SR         16000.0f
#define FRAME_LEN      320
#define HOP_LEN        160

typedef struct {
    float hamming[FRAME_LEN];
    float lag_win[LPC_ORDER + 1];
    float preemph_mem;
    float deemph_mem;
    float lattice_b[LPC_ORDER + 1];
    float exc_phase;
    uint32_t noise_state;
} LpcVocoder;

typedef struct {
    float a[LPC_ORDER + 1];       /* a[1..12] predictor coefficients */
    float k[LPC_ORDER + 1];       /* k[1..12] reflection coefficients */
    float pred_error;             /* final prediction error energy */
    float pred_gain_db;           /* 10*log10(R[0] / E) */
    int pitch_lag;                /* 0 = unvoiced, >0 = pitch period in samples */
    float voicing_strength;       /* normalized peak autocorrelation */
} LpcFrameParams;

void vocoder_init(LpcVocoder *v);
bool lpc_analyze_frame(LpcVocoder *v, const float *frame_pcm, LpcFrameParams *out);
void lpc_synthesize_lattice(LpcVocoder *v, const LpcFrameParams *params, float *out_pcm, int hop_len);

#endif
