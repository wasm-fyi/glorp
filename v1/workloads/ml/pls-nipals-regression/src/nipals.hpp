#pragma once
#include "matrix.hpp"
#include <stdint.h>

namespace pls {

struct PlsModel {
    uint32_t n_features = 0;
    uint32_t n_targets = 0;
    uint32_t n_components = 0;

    double *x_mean = nullptr;
    double *x_std = nullptr;
    double *y_mean = nullptr;
    double *y_std = nullptr;

    Matrix w_weights; /* [P, A] */
    Matrix p_loadings; /* [P, A] */
    Matrix q_loadings; /* [Q, A] */
    Matrix t_scores;   /* [N, A] */
    Matrix b_coef;     /* [P, Q] standardized regression coefficients */

    double *r2_x = nullptr; /* [A] */
    double *r2_y = nullptr; /* [A] */
    double *vip = nullptr;  /* [P] */

    void release();
};

bool fit_pls2_nipals(const Matrix &x_raw, const Matrix &y_raw, uint32_t n_components,
                     uint32_t max_iter, double tol, PlsModel &out);

void predict_pls2(const PlsModel &model, const Matrix &x_new, Matrix &y_pred);

double compute_rmse(const Matrix &y_true, const Matrix &y_pred);

void cross_validate_pls2(const Matrix &x_raw, const Matrix &y_raw, uint32_t n_components,
                         uint32_t n_folds, double *rmsecv_out);

} // namespace pls
