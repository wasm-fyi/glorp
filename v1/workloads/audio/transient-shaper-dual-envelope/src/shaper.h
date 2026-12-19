#ifndef SHAPER_H
#define SHAPER_H

#include <stdint.h>
#include <stddef.h>

typedef struct {
    float sample_rate;
    float fast_attack_coeff;
    float fast_release_coeff;
    float slow_attack_coeff;
    float slow_release_coeff;
    float env_fast;
    float env_slow;
    float gain_smooth;
    float attack_amt;   /* [-1.0, +1.0] */
    float sustain_amt;  /* [-1.0, +1.0] */
    float output_trim;
    uint32_t clip_events;
    float max_attack_diff;
    float max_sustain_diff;
} TransientShaper;

void shaper_init(TransientShaper *ts, float sample_rate);
void shaper_reset(TransientShaper *ts);
void shaper_set_params(TransientShaper *ts, float attack_amt, float sustain_amt, float output_trim);
void shaper_process_block(TransientShaper *ts, float *left, float *right, size_t n_frames);

#endif
