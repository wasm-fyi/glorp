#include "klt.hpp"

namespace klt {

static bool solve_3x3(double A[3][3], double b[3], double x[3]) {
    for (int col = 0; col < 3; ++col) {
        int piv = col;
        double best = fabs(A[col][col]);
        for (int r = col + 1; r < 3; ++r) {
            if (fabs(A[r][col]) > best) {
                best = fabs(A[r][col]);
                piv = r;
            }
        }
        if (best < 1e-9) return false;
        if (piv != col) {
            for (int c = col; c < 3; ++c) {
                double t = A[col][c];
                A[col][c] = A[piv][c];
                A[piv][c] = t;
            }
            double t = b[col];
            b[col] = b[piv];
            b[piv] = t;
        }
        double inv = 1.0 / A[col][col];
        for (int r = col + 1; r < 3; ++r) {
            double f = A[r][col] * inv;
            for (int c = col; c < 3; ++c) {
                A[r][c] -= f * A[col][c];
            }
            b[r] -= f * b[col];
        }
    }
    for (int r = 2; r >= 0; --r) {
        double s = b[r];
        for (int c = r + 1; c < 3; ++c) s -= A[r][c] * x[c];
        x[r] = s / A[r][r];
    }
    return true;
}

static bool fit_affine_from_indices(
    const float* px, const float* py,
    const float* qx, const float* qy,
    const int* idxs, int n,
    AffineModel& model
) {
    if (n < 3) return false;
    double M[3][3] = {};
    double rx[3] = {}, ry[3] = {};
    for (int k = 0; k < n; ++k) {
        int i = idxs[k];
        double v[3] = { static_cast<double>(px[i]), static_cast<double>(py[i]), 1.0 };
        for (int r = 0; r < 3; ++r) {
            for (int c = 0; c < 3; ++c) M[r][c] += v[r] * v[c];
            rx[r] += v[r] * static_cast<double>(qx[i]);
            ry[r] += v[r] * static_cast<double>(qy[i]);
        }
    }
    double M2[3][3];
    memcpy(M2, M, sizeof(M));
    double cx[3] = {}, cy[3] = {};
    if (!solve_3x3(M, rx, cx) || !solve_3x3(M2, ry, cy)) return false;

    model.a00 = static_cast<float>(cx[0]);
    model.a01 = static_cast<float>(cx[1]);
    model.tx  = static_cast<float>(cx[2]);
    model.a10 = static_cast<float>(cy[0]);
    model.a11 = static_cast<float>(cy[1]);
    model.ty  = static_cast<float>(cy[2]);
    return true;
}

AffineModel estimate_affine_ransac(
    const float* prev_x,
    const float* prev_y,
    const float* curr_x,
    const float* curr_y,
    bool* inlier_mask,
    int count,
    float inlier_thresh,
    uint64_t seed
) {
    AffineModel best;
    if (count < 3) {
        for (int i = 0; i < count; ++i) inlier_mask[i] = true;
        best.inliers = count;
        return best;
    }

    uint64_t rng = seed;
    const float th2 = inlier_thresh * inlier_thresh;
    int best_inliers = -1;
    float best_err = 1e9f;

    for (int iter = 0; iter < 64; ++iter) {
        int tri[3];
        tri[0] = static_cast<int>(glorp_splitmix64(&rng) % static_cast<uint64_t>(count));
        tri[1] = static_cast<int>(glorp_splitmix64(&rng) % static_cast<uint64_t>(count));
        tri[2] = static_cast<int>(glorp_splitmix64(&rng) % static_cast<uint64_t>(count));
        if (tri[0] == tri[1] || tri[1] == tri[2] || tri[0] == tri[2]) continue;

        AffineModel cand;
        if (!fit_affine_from_indices(prev_x, prev_y, curr_x, curr_y, tri, 3, cand)) continue;

        int inl = 0;
        float err_sum = 0.0f;
        for (int i = 0; i < count; ++i) {
            float pred_x = cand.a00 * prev_x[i] + cand.a01 * prev_y[i] + cand.tx;
            float pred_y = cand.a10 * prev_x[i] + cand.a11 * prev_y[i] + cand.ty;
            float dx = pred_x - curr_x[i];
            float dy = pred_y - curr_y[i];
            float d2 = dx * dx + dy * dy;
            if (d2 <= th2) {
                ++inl;
                err_sum += sqrtf(d2);
            }
        }

        if (inl > best_inliers || (inl == best_inliers && err_sum < best_err)) {
            best_inliers = inl;
            best_err = err_sum;
            best = cand;
        }
    }

    /* Least-squares refit over all consensus inliers */
    int inl_idx[kMaxTracks];
    int n_inl = 0;
    for (int i = 0; i < count; ++i) {
        float pred_x = best.a00 * prev_x[i] + best.a01 * prev_y[i] + best.tx;
        float pred_y = best.a10 * prev_x[i] + best.a11 * prev_y[i] + best.ty;
        float dx = pred_x - curr_x[i];
        float dy = pred_y - curr_y[i];
        bool ok = (dx * dx + dy * dy) <= th2;
        inlier_mask[i] = ok;
        if (ok && n_inl < kMaxTracks) inl_idx[n_inl++] = i;
    }

    if (n_inl >= 3) {
        AffineModel refit;
        if (fit_affine_from_indices(prev_x, prev_y, curr_x, curr_y, inl_idx, n_inl, refit)) {
            best = refit;
        }
    }

    float total_err = 0.0f;
    int final_inl = 0;
    for (int i = 0; i < count; ++i) {
        float pred_x = best.a00 * prev_x[i] + best.a01 * prev_y[i] + best.tx;
        float pred_y = best.a10 * prev_x[i] + best.a11 * prev_y[i] + best.ty;
        float dx = pred_x - curr_x[i];
        float dy = pred_y - curr_y[i];
        float d = sqrtf(dx * dx + dy * dy);
        inlier_mask[i] = (d <= inlier_thresh);
        if (inlier_mask[i]) {
            total_err += d;
            ++final_inl;
        }
    }
    best.inliers = final_inl;
    best.mean_err = final_inl > 0 ? total_err / static_cast<float>(final_inl) : 0.0f;
    return best;
}

} // namespace klt
