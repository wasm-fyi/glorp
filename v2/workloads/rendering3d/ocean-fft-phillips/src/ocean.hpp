#ifndef OCEAN_HPP
#define OCEAN_HPP

#include <stdint.h>
#include <stddef.h>
#include "kiss_fft.h"

static constexpr int OCEAN_N = 64;
static constexpr int OCEAN_CELLS = OCEAN_N * OCEAN_N;

struct OceanParams {
    float patch_size;
    float wind_speed;
    float wind_dir_x;
    float wind_dir_z;
    float phillips_a;
    float damping_l;
    float choppiness;
    float gravity;
};

struct OceanSpectrum {
    /* h0(k) and conj(h0(-k)) stored as interleaved (re, im) */
    float h0_re[OCEAN_CELLS];
    float h0_im[OCEAN_CELLS];
    float h0c_re[OCEAN_CELLS];
    float h0c_im[OCEAN_CELLS];
    float omega[OCEAN_CELLS];
    float kx_arr[OCEAN_CELLS];
    float kz_arr[OCEAN_CELLS];
    float inv_k_arr[OCEAN_CELLS];
};

struct OceanFrame {
    float height[OCEAN_CELLS];
    float disp_x[OCEAN_CELLS];
    float disp_z[OCEAN_CELLS];
    float norm_x[OCEAN_CELLS];
    float norm_y[OCEAN_CELLS];
    float norm_z[OCEAN_CELLS];
    float jacobian[OCEAN_CELLS];
    uint32_t foam_count;
    float spec_energy;
    float spatial_energy;
    float max_crest;
};

void ocean_init_spectrum(OceanSpectrum *spec, const OceanParams &params, uint64_t seed);
void ocean_evaluate_frame(const OceanSpectrum *spec, const OceanParams &params, float time_s, OceanFrame *out);

#endif // OCEAN_HPP
