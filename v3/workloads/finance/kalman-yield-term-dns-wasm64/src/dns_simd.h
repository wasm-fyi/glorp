#ifndef DNS_SIMD_H
#define DNS_SIMD_H

#include <stdint.h>

void dns_compute_loadings(const double *taus, double lambda, double *H_out, int n_mat);
void dns_predict_yields_simd(const double *H, const double *x3, const double *y_obs,
                             double *y_pred, double *innov, int n_mat);
void dns_build_innov_cov_simd(const double *H, const double *P3x3, const double *R_diag,
                              double *S_out, int n_mat);
int64_t dns_quantize_sat_i64(double x, double scale);

#endif
