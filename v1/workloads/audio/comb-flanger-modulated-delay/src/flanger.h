#ifndef GLORP_FLANGER_H
#define GLORP_FLANGER_H

#include <stddef.h>
#include <stdint.h>

#define DELAY_BUF_SIZE 4096u
#define DELAY_BUF_MASK (DELAY_BUF_SIZE - 1u)

typedef enum {
    LFO_SINE = 0,
    LFO_TRIANGLE = 1,
} LfoShape;

typedef enum {
    INTERP_LINEAR = 0,
    INTERP_HERMITE = 1,
} DelayInterp;

typedef struct {
    float sample_rate;
    float base_delay_ms;
    float mod_depth_ms;
    float lfo_rate_hz;
    float feedback;       /* [-0.92, 0.92] */
    float wet_mix;        /* [0.0, 1.0] */
    float stereo_phase;   /* [0.0, 0.5] cycles */
    LfoShape lfo_shape;
    DelayInterp interp;
} FlangerParams;

typedef struct {
    float *buf_l;
    float *buf_r;
    uint32_t write_pos;
    double lfo_phase;
    double lfo_inc;
    float dc_x_l, dc_y_l;
    float dc_x_r, dc_y_r;
    FlangerParams params;
} StereoFlanger;

int flanger_init(StereoFlanger *f, const FlangerParams *params);
float delay_read_linear(const float *buf, uint32_t write_pos, float delay_samples);
float delay_read_hermite(const float *buf, uint32_t write_pos, float delay_samples);
void flanger_process_block(
    StereoFlanger *f,
    const float *in_l,
    const float *in_r,
    float *out_l,
    float *out_r,
    size_t num_frames
);

#endif
