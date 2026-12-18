#include "slic.h"
#include "xxhash.h"
#include <math.h>
#include <stdlib.h>

static inline float srgb_to_linear(uint8_t c8) {
    float c = (float)c8 * (1.0f / 255.0f);
    if (c <= 0.04045f) {
        return c * (1.0f / 12.92f);
    }
    return powf((c + 0.055f) * (1.0f / 1.055f), 2.4f);
}

static inline float lab_f(float t) {
    if (t > 0.008856f) {
        return powf(t, 1.0f / 3.0f);
    }
    return 7.787f * t + (16.0f / 116.0f);
}

static void rgb_to_lab(uint8_t r8, uint8_t g8, uint8_t b8, float *out_l, float *out_a, float *out_b) {
    float r = srgb_to_linear(r8);
    float g = srgb_to_linear(g8);
    float b = srgb_to_linear(b8);

    /* sRGB -> CIE XYZ (D65) */
    float x = (0.4124564f * r + 0.3575761f * g + 0.1804375f * b) / 0.95047f;
    float y = (0.2126729f * r + 0.7151522f * g + 0.0721750f * b) / 1.00000f;
    float z = (0.0193339f * r + 0.1191920f * g + 0.9503041f * b) / 1.08883f;

    float fx = lab_f(x);
    float fy = lab_f(y);
    float fz = lab_f(z);

    *out_l = 116.0f * fy - 16.0f;
    *out_a = 500.0f * (fx - fy);
    *out_b = 200.0f * (fy - fz);
}

static float lab_grad_sq(const float *lab, int w, int h, int x, int y) {
    int xm = x > 0 ? x - 1 : 0;
    int xp = x + 1 < w ? x + 1 : w - 1;
    int ym = y > 0 ? y - 1 : 0;
    int yp = y + 1 < h ? y + 1 : h - 1;

    size_t i_xm = ((size_t)y * (size_t)w + (size_t)xm) * 3u;
    size_t i_xp = ((size_t)y * (size_t)w + (size_t)xp) * 3u;
    size_t i_ym = ((size_t)ym * (size_t)w + (size_t)x) * 3u;
    size_t i_yp = ((size_t)yp * (size_t)w + (size_t)x) * 3u;

    float dlx = lab[i_xp + 0] - lab[i_xm + 0];
    float dax = lab[i_xp + 1] - lab[i_xm + 1];
    float dbx = lab[i_xp + 2] - lab[i_xm + 2];
    float dly = lab[i_yp + 0] - lab[i_ym + 0];
    float day = lab[i_yp + 1] - lab[i_ym + 1];
    float dby = lab[i_yp + 2] - lab[i_ym + 2];

    return dlx * dlx + dax * dax + dbx * dbx + dly * dly + day * day + dby * dby;
}

static int enforce_connectivity(int w, int h, int k_count, const int32_t *labels, int32_t *out_labels) {
    size_t n = (size_t)w * (size_t)h;
    int32_t *qx = (int32_t *)malloc(n * sizeof(int32_t));
    int32_t *qy = (int32_t *)malloc(n * sizeof(int32_t));
    for (size_t i = 0; i < n; i++) {
        out_labels[i] = -1;
    }

    int min_size = (int)(n / (size_t)(k_count > 0 ? k_count : 1)) / 4;
    if (min_size < 4) min_size = 4;

    static const int dx4[4] = {-1, 0, 1, 0};
    static const int dy4[4] = {0, -1, 0, 1};

    int next_label = 0;
    int adj_label = 0;

    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            size_t start_idx = (size_t)y * (size_t)w + (size_t)x;
            if (out_labels[start_idx] >= 0) continue;

            int32_t orig = labels[start_idx];
            out_labels[start_idx] = next_label;
            qx[0] = x;
            qy[0] = y;
            int count = 1;

            /* Find an already-assigned neighbor label in case this component is an orphan */
            for (int d = 0; d < 4; d++) {
                int nx = x + dx4[d];
                int ny = y + dy4[d];
                if (nx >= 0 && nx < w && ny >= 0 && ny < h) {
                    int32_t nb = out_labels[(size_t)ny * (size_t)w + (size_t)nx];
                    if (nb >= 0) {
                        adj_label = nb;
                    }
                }
            }

            for (int head = 0; head < count; head++) {
                int cx = qx[head];
                int cy = qy[head];
                for (int d = 0; d < 4; d++) {
                    int nx = cx + dx4[d];
                    int ny = cy + dy4[d];
                    if (nx >= 0 && nx < w && ny >= 0 && ny < h) {
                        size_t ni = (size_t)ny * (size_t)w + (size_t)nx;
                        if (out_labels[ni] < 0 && labels[ni] == orig) {
                            out_labels[ni] = next_label;
                            qx[count] = nx;
                            qy[count] = ny;
                            count++;
                        }
                    }
                }
            }

            if (count <= min_size && next_label > 0) {
                for (int i = 0; i < count; i++) {
                    out_labels[(size_t)qy[i] * (size_t)w + (size_t)qx[i]] = adj_label;
                }
            } else {
                next_label++;
            }
        }
    }

    free(qy);
    free(qx);
    return next_label;
}

SlicResult slic_segment(const SlicImage *img, int step_s, float compactness_m, int iterations) {
    int w = img->width;
    int h = img->height;
    size_t n = (size_t)w * (size_t)h;

    float *lab = (float *)malloc(n * 3u * sizeof(float));
    int32_t *labels = (int32_t *)malloc(n * sizeof(int32_t));
    int32_t *clean_labels = (int32_t *)malloc(n * sizeof(int32_t));
    float *dists = (float *)malloc(n * sizeof(float));

    for (size_t i = 0; i < n; i++) {
        rgb_to_lab(
            img->rgb[i * 3u + 0],
            img->rgb[i * 3u + 1],
            img->rgb[i * 3u + 2],
            &lab[i * 3u + 0],
            &lab[i * 3u + 1],
            &lab[i * 3u + 2]
        );
    }

    int cols = (w + step_s - 1) / step_s;
    int rows = (h + step_s - 1) / step_s;
    int max_k = cols * rows;
    SlicCenter *centers = (SlicCenter *)malloc((size_t)max_k * sizeof(SlicCenter));
    int k_count = 0;

    /* Grid initialization with 3x3 lowest-gradient perturbation */
    for (int gy = step_s / 2; gy < h; gy += step_s) {
        for (int gx = step_s / 2; gx < w; gx += step_s) {
            int best_x = gx;
            int best_y = gy;
            float best_g = 1e30f;
            for (int dy = -1; dy <= 1; dy++) {
                for (int dx = -1; dx <= 1; dx++) {
                    int nx = gx + dx;
                    int ny = gy + dy;
                    if (nx >= 0 && nx < w && ny >= 0 && ny < h) {
                        float g = lab_grad_sq(lab, w, h, nx, ny);
                        if (g < best_g) {
                            best_g = g;
                            best_x = nx;
                            best_y = ny;
                        }
                    }
                }
            }
            size_t idx = ((size_t)best_y * (size_t)w + (size_t)best_x) * 3u;
            centers[k_count].l = lab[idx + 0];
            centers[k_count].a = lab[idx + 1];
            centers[k_count].b = lab[idx + 2];
            centers[k_count].x = (float)best_x;
            centers[k_count].y = (float)best_y;
            k_count++;
        }
    }

    float *acc_l = (float *)malloc((size_t)k_count * sizeof(float));
    float *acc_a = (float *)malloc((size_t)k_count * sizeof(float));
    float *acc_b = (float *)malloc((size_t)k_count * sizeof(float));
    float *acc_x = (float *)malloc((size_t)k_count * sizeof(float));
    float *acc_y = (float *)malloc((size_t)k_count * sizeof(float));
    int32_t *acc_cnt = (int32_t *)malloc((size_t)k_count * sizeof(int32_t));

    float spatial_wt = (compactness_m / (float)step_s);
    spatial_wt *= spatial_wt;

    for (int it = 0; it < iterations; it++) {
        for (size_t i = 0; i < n; i++) {
            dists[i] = 1e30f;
            labels[i] = -1;
        }

        /* Bounded 2S x 2S local k-means assignment */
        for (int k = 0; k < k_count; k++) {
            int cx = (int)(centers[k].x + 0.5f);
            int cy = (int)(centers[k].y + 0.5f);
            int x0 = cx - step_s; if (x0 < 0) x0 = 0;
            int x1 = cx + step_s; if (x1 >= w) x1 = w - 1;
            int y0 = cy - step_s; if (y0 < 0) y0 = 0;
            int y1 = cy + step_s; if (y1 >= h) y1 = h - 1;

            for (int y = y0; y <= y1; y++) {
                float dy = (float)y - centers[k].y;
                float dy2 = dy * dy;
                size_t row_off = (size_t)y * (size_t)w;
                for (int x = x0; x <= x1; x++) {
                    size_t p = row_off + (size_t)x;
                    float dx = (float)x - centers[k].x;
                    float ds2 = dx * dx + dy2;

                    float dl = lab[p * 3u + 0] - centers[k].l;
                    float da = lab[p * 3u + 1] - centers[k].a;
                    float db = lab[p * 3u + 2] - centers[k].b;
                    float dc2 = dl * dl + da * da + db * db;

                    float d = dc2 + ds2 * spatial_wt;
                    if (d < dists[p]) {
                        dists[p] = d;
                        labels[p] = k;
                    }
                }
            }
        }

        for (int k = 0; k < k_count; k++) {
            acc_l[k] = 0.0f;
            acc_a[k] = 0.0f;
            acc_b[k] = 0.0f;
            acc_x[k] = 0.0f;
            acc_y[k] = 0.0f;
            acc_cnt[k] = 0;
        }

        for (int y = 0; y < h; y++) {
            size_t row_off = (size_t)y * (size_t)w;
            for (int x = 0; x < w; x++) {
                size_t p = row_off + (size_t)x;
                int32_t k = labels[p];
                if (k >= 0) {
                    acc_l[k] += lab[p * 3u + 0];
                    acc_a[k] += lab[p * 3u + 1];
                    acc_b[k] += lab[p * 3u + 2];
                    acc_x[k] += (float)x;
                    acc_y[k] += (float)y;
                    acc_cnt[k]++;
                }
            }
        }

        for (int k = 0; k < k_count; k++) {
            if (acc_cnt[k] > 0) {
                float inv = 1.0f / (float)acc_cnt[k];
                centers[k].l = acc_l[k] * inv;
                centers[k].a = acc_a[k] * inv;
                centers[k].b = acc_b[k] * inv;
                centers[k].x = acc_x[k] * inv;
                centers[k].y = acc_y[k] * inv;
            }
        }
    }

    int final_labels = enforce_connectivity(w, h, k_count, labels, clean_labels);

    /* Compute boundary pixels and mean per-pixel color residual */
    int boundaries = 0;
    float sum_err = 0.0f;
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            size_t p = (size_t)y * (size_t)w + (size_t)x;
            int32_t lbl = clean_labels[p];
            int is_bnd = 0;
            if (x + 1 < w && clean_labels[p + 1] != lbl) is_bnd = 1;
            if (y + 1 < h && clean_labels[p + (size_t)w] != lbl) is_bnd = 1;
            boundaries += is_bnd;

            int32_t ok = labels[p];
            if (ok >= 0) {
                float dl = lab[p * 3u + 0] - centers[ok].l;
                float da = lab[p * 3u + 1] - centers[ok].a;
                float db = lab[p * 3u + 2] - centers[ok].b;
                sum_err += sqrtf(dl * dl + da * da + db * db);
            }
        }
    }

    uint64_t h1 = XXH64(clean_labels, n * sizeof(int32_t), 0x51C00001ULL);
    uint64_t h2 = XXH64(centers, (size_t)k_count * sizeof(SlicCenter), h1);

    SlicResult res;
    res.num_clusters = k_count;
    res.num_final_labels = final_labels;
    res.boundary_pixels = boundaries;
    res.mean_lab_err = sum_err / (float)n;
    res.digest = h2 ^ ((uint64_t)boundaries << 32) ^ (uint64_t)final_labels;

    free(acc_cnt);
    free(acc_y);
    free(acc_x);
    free(acc_b);
    free(acc_a);
    free(acc_l);
    free(centers);
    free(dists);
    free(clean_labels);
    free(labels);
    free(lab);
    return res;
}
