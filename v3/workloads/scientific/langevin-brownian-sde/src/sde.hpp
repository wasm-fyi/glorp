#ifndef SDE_HPP
#define SDE_HPP

#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"

struct SdeStats {
    double mean;
    double variance;
    double skewness;
    double strong_l1_diff;
    uint32_t crossings;
};

extern "C" {
void sde_mm_reset(void);
void sde_mm_store(int32_t bank, const void *src_ptr, int32_t nbytes);
void sde_mm_load(int32_t bank, void *dst_ptr, int32_t nbytes);
}

SdeStats run_coupled_heston_milstein(double *out_milstein, double *out_euler, int n_paths, int n_steps, uint64_t seed);
SdeStats run_langevin_double_well(double *out_x, int n_paths, int n_steps, uint64_t seed);
double sde_reduce_sum_tail(const double *arr, int n);

#endif
