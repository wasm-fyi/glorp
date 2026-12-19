#include "lsd.hpp"

namespace lsd {

static inline bool is_aligned(float angle, float theta, float prec) {
    if (angle == kNotDef) return false;
    return angle_diff(angle, theta) <= prec;
}

void grow_region(
    const ImageF& angles,
    const ImageF& modgrad,
    Buffer<uint8_t>& used,
    int seed_x,
    int seed_y,
    float prec,
    PixelCoord* reg,
    int max_reg,
    int& out_reg_size,
    float& out_reg_angle
) {
    const int w = angles.width;
    const int h = angles.height;
    size_t sidx = static_cast<size_t>(seed_y) * w + seed_x;

    float reg_angle = angles[sidx];
    float sumdx = cosf(reg_angle);
    float sumdy = sinf(reg_angle);

    reg[0] = { static_cast<int16_t>(seed_x), static_cast<int16_t>(seed_y) };
    used[sidx] = kUsed;
    int reg_size = 1;
    (void)modgrad;

    for (int i = 0; i < reg_size; ++i) {
        int cx = reg[i].x;
        int cy = reg[i].y;
        int x0 = cx > 0 ? cx - 1 : 0;
        int x1 = cx + 1 < w ? cx + 1 : w - 1;
        int y0 = cy > 0 ? cy - 1 : 0;
        int y1 = cy + 1 < h ? cy + 1 : h - 1;

        for (int yy = y0; yy <= y1; ++yy) {
            for (int xx = x0; xx <= x1; ++xx) {
                size_t nidx = static_cast<size_t>(yy) * w + xx;
                if (used[nidx] == kNotUsed && is_aligned(angles[nidx], reg_angle, prec)) {
                    used[nidx] = kUsed;
                    if (reg_size < max_reg) {
                        reg[reg_size++] = { static_cast<int16_t>(xx), static_cast<int16_t>(yy) };
                    }
                    sumdx += cosf(angles[nidx]);
                    sumdy += sinf(angles[nidx]);
                    reg_angle = atan2f_fast(sumdy, sumdx);
                }
            }
        }
    }

    out_reg_size = reg_size;
    out_reg_angle = reg_angle;
}

static float get_theta(const PixelCoord* reg, int reg_size, float x, float y,
                       const ImageF& modgrad, float reg_angle, float prec) {
    double ixx = 0.0;
    double iyy = 0.0;
    double ixy = 0.0;

    for (int i = 0; i < reg_size; ++i) {
        double dx = static_cast<double>(reg[i].x) - static_cast<double>(x);
        double dy = static_cast<double>(reg[i].y) - static_cast<double>(y);
        double wt = static_cast<double>(modgrad.at(reg[i].x, reg[i].y));
        ixx += dy * dy * wt;
        iyy += dx * dx * wt;
        ixy -= dx * dy * wt;
    }

    double lambda = 0.5 * (ixx + iyy - sqrt((ixx - iyy) * (ixx - iyy) + 4.0 * ixy * ixy));
    double theta;
    if (fabs(ixx) > fabs(iyy)) {
        theta = atan2(lambda - ixx, ixy);
    } else {
        theta = atan2(ixy, lambda - iyy);
    }

    if (angle_diff(static_cast<float>(theta), reg_angle) > prec) {
        theta += static_cast<double>(kPi);
    }
    float ft = static_cast<float>(theta);
    while (ft <= -kPi) ft += kTwoPi;
    while (ft > kPi) ft -= kTwoPi;
    return ft;
}

void fit_region_rect(
    const PixelCoord* reg,
    int reg_size,
    const ImageF& modgrad,
    float reg_angle,
    float prec,
    float p,
    LsdRect& rect
) {
    double x = 0.0, y = 0.0, sum_w = 0.0;
    for (int i = 0; i < reg_size; ++i) {
        double wt = static_cast<double>(modgrad.at(reg[i].x, reg[i].y));
        x += static_cast<double>(reg[i].x) * wt;
        y += static_cast<double>(reg[i].y) * wt;
        sum_w += wt;
    }
    if (sum_w <= 0.0) sum_w = 1.0;
    x /= sum_w;
    y /= sum_w;

    float theta = get_theta(reg, reg_size, static_cast<float>(x), static_cast<float>(y),
                            modgrad, reg_angle, prec);
    float dx = cosf(theta);
    float dy = sinf(theta);

    float l_min = 0.0f, l_max = 0.0f;
    float w_min = 0.0f, w_max = 0.0f;
    for (int i = 0; i < reg_size; ++i) {
        float px = static_cast<float>(reg[i].x) - static_cast<float>(x);
        float py = static_cast<float>(reg[i].y) - static_cast<float>(y);
        float l = px * dx + py * dy;
        float w = -px * dy + py * dx;
        if (l > l_max) l_max = l;
        if (l < l_min) l_min = l;
        if (w > w_max) w_max = w;
        if (w < w_min) w_min = w;
    }

    rect.x1 = static_cast<float>(x) + l_min * dx;
    rect.y1 = static_cast<float>(y) + l_min * dy;
    rect.x2 = static_cast<float>(x) + l_max * dx;
    rect.y2 = static_cast<float>(y) + l_max * dy;
    rect.width = w_max - w_min;
    if (rect.width < 1.0f) rect.width = 1.0f;
    rect.x = static_cast<float>(x);
    rect.y = static_cast<float>(y);
    rect.theta = theta;
    rect.dx = dx;
    rect.dy = dy;
    rect.prec = prec;
    rect.p = p;
}

static bool reduce_region_radius(
    const ImageF& angles,
    const ImageF& modgrad,
    Buffer<uint8_t>& used,
    PixelCoord* reg,
    int& reg_size,
    float& reg_angle,
    float prec,
    float density_th,
    LsdRect& rect
) {
    float density = static_cast<float>(reg_size) /
                    (sqrtf((rect.x2 - rect.x1) * (rect.x2 - rect.x1) +
                           (rect.y2 - rect.y1) * (rect.y2 - rect.y1)) * rect.width + 1e-6f);
    if (density >= density_th) return true;

    float xc = static_cast<float>(reg[0].x);
    float yc = static_cast<float>(reg[0].y);
    float rad1 = sqrtf((xc - rect.x1) * (xc - rect.x1) + (yc - rect.y1) * (yc - rect.y1));
    float rad2 = sqrtf((xc - rect.x2) * (xc - rect.x2) + (yc - rect.y2) * (yc - rect.y2));
    float rad = rad1 > rad2 ? rad1 : rad2;

    const int w = angles.width;
    while (density < density_th) {
        rad *= 0.75f;
        int i = 0;
        while (i < reg_size) {
            float dx = static_cast<float>(reg[i].x) - xc;
            float dy = static_cast<float>(reg[i].y) - yc;
            if (sqrtf(dx * dx + dy * dy) > rad) {
                used[static_cast<size_t>(reg[i].y) * w + reg[i].x] = kNotUsed;
                reg[i] = reg[--reg_size];
            } else {
                ++i;
            }
        }
        if (reg_size < 2) return false;
        fit_region_rect(reg, reg_size, modgrad, reg_angle, prec, rect.p, rect);
        density = static_cast<float>(reg_size) /
                  (sqrtf((rect.x2 - rect.x1) * (rect.x2 - rect.x1) +
                         (rect.y2 - rect.y1) * (rect.y2 - rect.y1)) * rect.width + 1e-6f);
    }
    return true;
}

bool refine_region(
    const ImageF& angles,
    const ImageF& modgrad,
    Buffer<uint8_t>& used,
    PixelCoord* reg,
    int& reg_size,
    float& reg_angle,
    float prec,
    float density_th,
    LsdRect& rect
) {
    float len = sqrtf((rect.x2 - rect.x1) * (rect.x2 - rect.x1) +
                      (rect.y2 - rect.y1) * (rect.y2 - rect.y1));
    float density = static_cast<float>(reg_size) / (len * rect.width + 1e-6f);
    if (density >= density_th) return true;

    const int w = angles.width;
    const int h = angles.height;

    /* Estimate local angular variance near seed and re-grow if possible */
    float ang_ref = angles.at(reg[0].x, reg[0].y);
    float s_sum = 0.0f;
    int s_cnt = 0;
    for (int i = 0; i < reg_size; ++i) {
        float dx = static_cast<float>(reg[i].x - reg[0].x);
        float dy = static_cast<float>(reg[i].y - reg[0].y);
        if (sqrtf(dx * dx + dy * dy) < rect.width) {
            float d = angle_diff_signed(angles.at(reg[i].x, reg[i].y), ang_ref);
            s_sum += d * d;
            ++s_cnt;
        }
    }
    float mean_ang = s_cnt > 0 ? sqrtf(s_sum / static_cast<float>(s_cnt)) : 0.0f;
    float new_prec = (mean_ang > 0.0f) ? 2.0f * mean_ang : prec;
    if (new_prec >= prec) {
        return reduce_region_radius(angles, modgrad, used, reg, reg_size, reg_angle, prec, density_th, rect);
    }

    /* Unmark current region and regrow with tighter angular threshold */
    for (int i = 0; i < reg_size; ++i) {
        used[static_cast<size_t>(reg[i].y) * w + reg[i].x] = kNotUsed;
    }
    int max_reg = w * h;
    grow_region(angles, modgrad, used, reg[0].x, reg[0].y, new_prec, reg, max_reg, reg_size, reg_angle);
    if (reg_size < 2) return false;

    fit_region_rect(reg, reg_size, modgrad, reg_angle, new_prec, new_prec / kPi, rect);
    len = sqrtf((rect.x2 - rect.x1) * (rect.x2 - rect.x1) +
                (rect.y2 - rect.y1) * (rect.y2 - rect.y1));
    density = static_cast<float>(reg_size) / (len * rect.width + 1e-6f);
    if (density < density_th) {
        return reduce_region_radius(angles, modgrad, used, reg, reg_size, reg_angle, new_prec, density_th, rect);
    }
    return true;
}

} // namespace lsd
