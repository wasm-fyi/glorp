#include "espcn.hpp"

namespace espcn {

void subpixel_shuffle_3x_add_skip(
    const TensorF32& feat3,
    const float* bicubic_hr,
    float* out_hr,
    int lr_w,
    int lr_h
) {
    const int hr_w = lr_w * 3;
    const float residual_gain = 0.085f;

    for (int ly = 0; ly < lr_h; ++ly) {
        for (int lx = 0; lx < lr_w; ++lx) {
            const float* sub = feat3.pixel(ly, lx);
            for (int dy = 0; dy < 3; ++dy) {
                int hy = ly * 3 + dy;
                for (int dx = 0; dx < 3; ++dx) {
                    int hx = lx * 3 + dx;
                    int idx = hy * hr_w + hx;
                    float res = sub[dy * 3 + dx] * residual_gain;
                    float v = bicubic_hr[idx] + res;
                    if (v < 0.0f) v = 0.0f;
                    if (v > 1.0f) v = 1.0f;
                    out_hr[idx] = v;
                }
            }
        }
    }
}

double compute_psnr(const float* ref, const float* pred, int n) {
    double mse = 0.0;
    for (int i = 0; i < n; ++i) {
        double d = static_cast<double>(ref[i]) - static_cast<double>(pred[i]);
        mse += d * d;
    }
    mse /= static_cast<double>(n);
    if (mse < 1e-12) return 100.0;
    return -10.0 * (log(mse) * 0.43429448190325182765);
}

} // namespace espcn
