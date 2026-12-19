#ifndef INTERPOLATOR_HPP
#define INTERPOLATOR_HPP

#include <stdint.h>

extern "C" {
void interp_mm_reset(void);
void interp_mm_write_f32(int32_t table_idx, int32_t sample_idx, float val);
float interp_mm_read_catmull_rom(int32_t table_idx, float phase, int32_t len);
}

#endif /* INTERPOLATOR_HPP */
