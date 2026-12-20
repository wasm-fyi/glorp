#ifndef GLORP_FDN_H
#define GLORP_FDN_H

#include <stddef.h>
#include <stdint.h>

#define FDN_CHANNELS 8
#define FDN_MAX_DELAY 4096
#define FDN_DELAY_MASK (FDN_MAX_DELAY - 1)
#define EARLY_BUF_LEN 2048
#define EARLY_BUF_MASK (EARLY_BUF_LEN - 1)

typedef struct {
    /* 8 coprime delay line ring buffers */
    float lines[FDN_CHANNELS][FDN_MAX_DELAY];
    uint32_t write_pos;
    float base_delay[FDN_CHANNELS];
    float lfo_phase[FDN_CHANNELS];
    float lfo_inc[FDN_CHANNELS];
    float lfo_depth[FDN_CHANNELS];

    /* 1-pole lowpass damping filters and RT60 feedback gains */
    float fb_gain[FDN_CHANNELS] __attribute__((aligned(16)));
    float damp_coeff[FDN_CHANNELS] __attribute__((aligned(16)));
    float damp_state[FDN_CHANNELS] __attribute__((aligned(16)));

    /* Early reflections pre-delay line */
    float early_buf[EARLY_BUF_LEN];
    uint32_t early_pos;

    float wet_mix;
    float dry_mix;
} FdnReverb;

void fdn_init(FdnReverb *fdn, float sample_rate, float rt60_sec, float damping_hz);
void fdn_process_stereo(FdnReverb *fdn, float in_l, float in_r, float *out_l, float *out_r);

#endif
