#pragma once

#include <stddef.h>
#include <stdint.h>

namespace remez {

using TargetFn = double (*)(double x);

struct RemezConfig {
    TargetFn fn;
    double a;
    double b;
    int degree;
    int max_iters;
    double tol;
};

struct RemezResult {
    int degree;
    int iters;
    bool converged;
    double a;
    double b;
    double equiosc_err;
    double max_err;
    double min_ref_err;
    double simd_rms_err;
    double cheb_coeffs[16];
    double mono_coeffs[16];
    double ref_u[18];
};

double ref_exp(double x);
double ref_erf(double x);
double ref_sin(double x);
double ref_log1p(double x);

RemezResult fit_minimax(const RemezConfig& cfg);

} // namespace remez
