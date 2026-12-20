#pragma once
#include <stdint.h>

// Process `len` samples through a 4-phase, 12-tap polyphase FIR bank.
// `coeffs_4x12` stores 12 tap groups of 4 phase coefficients: [p0, p1, p2, p3] per tap.
// Returns the linear true-peak amplitude across all 4x oversampled points,
// updates `*clip_count_out` with number of oversampled points > clip_thresh,
// and folds quantized outputs into `*acc_hash`.
float polyphase4x_true_peak_simd(
    const float* samples,
    int32_t len,
    const float* coeffs_4x12,
    float* delay_12,
    float clip_thresh,
    uint32_t* clip_count_out,
    uint64_t* acc_hash
);
