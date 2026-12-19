#pragma once

#include <stddef.h>
#include <stdint.h>

namespace blosc2 {

void gen_seismic_f32(float* out, size_t count, uint64_t seed);
void gen_orbital_f64(double* out, size_t count, uint64_t seed);
void gen_timestamps_i32(int32_t* out, size_t count, uint64_t seed);
void gen_adc_waveform_i16(int16_t* out, size_t count, uint64_t seed);
void gen_lidar_extreme_f32(float* out, size_t count, uint64_t seed);

} // namespace blosc2
