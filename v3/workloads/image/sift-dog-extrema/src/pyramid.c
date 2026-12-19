#include "sift.h"

#define MAX_KHALF 24

SiftImage sift_image_alloc(int w, int h) {
    SiftImage img;
    img.width = w;
    img.height = h;
    img.data = (float *)glorp_calloc((size_t)w * (size_t)h, sizeof(float));
    return img;
}

static int build_gaussian_kernel(float sigma, float *kernel) {
    int radius = (int)ceilf(sigma * 3.0f);
    if (radius < 1) radius = 1;
    if (radius > MAX_KHALF) radius = MAX_KHALF;

    float inv_2s2 = 1.0f / (2.0f * sigma * sigma);
    float sum = 0.0f;
    for (int i = -radius; i <= radius; i++) {
        float w = expf(-(float)(i * i) * inv_2s2);
        kernel[i + radius] = w;
        sum += w;
    }
    float inv_sum = 1.0f / sum;
    for (int i = 0; i <= 2 * radius; i++) {
        kernel[i] *= inv_sum;
    }
    return radius;
}

/* Separable 1D Gaussian blur using Wasm 3.0 Relaxed SIMD FMA */
void sift_gaussian_blur(const SiftImage *src, SiftImage *dst, float sigma) {
    float kernel[2 * MAX_KHALF + 1];
    int rad = build_gaussian_kernel(sigma, kernel);
    int w = src->width;
    int h = src->height;

    float *tmp = (float *)glorp_malloc((size_t)w * (size_t)h * sizeof(float));

    /* Horizontal pass */
    for (int y = 0; y < h; y++) {
        const float *srow = src->data + (size_t)y * (size_t)w;
        float *trow = tmp + (size_t)y * (size_t)w;

        /* Left border */
        int x_start = rad < w ? rad : w;
        for (int x = 0; x < x_start; x++) {
            float acc = 0.0f;
            for (int k = -rad; k <= rad; k++) {
                int sx = sift_clampi(x + k, 0, w - 1);
                acc += srow[sx] * kernel[k + rad];
            }
            trow[x] = acc;
        }

        /* Interior vectorized 4-wide with Relaxed SIMD FMA */
        int x = x_start;
        int x_limit = w - rad;
        for (; x + 4 <= x_limit; x += 4) {
            v128_t acc = wasm_f32x4_splat(0.0f);
            for (int k = -rad; k <= rad; k++) {
                v128_t vk = wasm_f32x4_splat(kernel[k + rad]);
                v128_t vx = wasm_v128_load(srow + x + k);
                acc = wasm_f32x4_relaxed_madd(vx, vk, acc);
            }
            wasm_v128_store(trow + x, acc);
        }

        /* Right remainder + border */
        for (; x < w; x++) {
            float acc = 0.0f;
            for (int k = -rad; k <= rad; k++) {
                int sx = sift_clampi(x + k, 0, w - 1);
                acc += srow[sx] * kernel[k + rad];
            }
            trow[x] = acc;
        }
    }

    /* Vertical pass vectorized 4 columns at a time with Relaxed SIMD FMA */
    for (int y = 0; y < h; y++) {
        float *drow = dst->data + (size_t)y * (size_t)w;

        int x = 0;
        for (; x + 4 <= w; x += 4) {
            v128_t acc = wasm_f32x4_splat(0.0f);
            for (int k = -rad; k <= rad; k++) {
                int sy = sift_clampi(y + k, 0, h - 1);
                v128_t vk = wasm_f32x4_splat(kernel[k + rad]);
                v128_t vy = wasm_v128_load(tmp + (size_t)sy * (size_t)w + x);
                acc = wasm_f32x4_relaxed_madd(vy, vk, acc);
            }
            wasm_v128_store(drow + x, acc);
        }
        for (; x < w; x++) {
            float acc = 0.0f;
            for (int k = -rad; k <= rad; k++) {
                int sy = sift_clampi(y + k, 0, h - 1);
                acc += tmp[(size_t)sy * (size_t)w + x] * kernel[k + rad];
            }
            drow[x] = acc;
        }
    }

    glorp_free(tmp);
}

static void downsample_2x(const SiftImage *src, SiftImage *dst) {
    int dw = dst->width;
    int dh = dst->height;
    int sw = src->width;
    for (int y = 0; y < dh; y++) {
        const float *srow = src->data + (size_t)(y * 2) * (size_t)sw;
        float *drow = dst->data + (size_t)y * (size_t)dw;
        for (int x = 0; x < dw; x++) {
            drow[x] = srow[x * 2];
        }
    }
}

static void compute_dog_layer(const SiftImage *hi, const SiftImage *lo, SiftImage *dog) {
    size_t n = (size_t)hi->width * (size_t)hi->height;
    size_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t va = wasm_v128_load(hi->data + i);
        v128_t vb = wasm_v128_load(lo->data + i);
        wasm_v128_store(dog->data + i, wasm_f32x4_sub(va, vb));
    }
    for (; i < n; i++) {
        dog->data[i] = hi->data[i] - lo->data[i];
    }
}

static void compute_gradients(const SiftImage *img, SiftImage *mag, SiftImage *ori) {
    int w = img->width;
    int h = img->height;
    for (int y = 1; y < h - 1; y++) {
        const float *rm = img->data + (size_t)(y - 1) * (size_t)w;
        const float *r0 = img->data + (size_t)y * (size_t)w;
        const float *rp = img->data + (size_t)(y + 1) * (size_t)w;
        float *mrow = mag->data + (size_t)y * (size_t)w;
        float *orow = ori->data + (size_t)y * (size_t)w;
        for (int x = 1; x < w - 1; x++) {
            float dx = 0.5f * (r0[x + 1] - r0[x - 1]);
            float dy = 0.5f * (rp[x] - rm[x]);
            mrow[x] = sqrtf(dx * dx + dy * dy);
            orow[x] = (float)atan2((double)dy, (double)dx);
        }
    }
}

void sift_build_pyramid(const SiftImage *base, SiftPyramid *pyr) {
    const float sigma0 = 1.6f;
    const float init_sigma = 0.5f;
    const float k = expf((1.0f / (float)SIFT_INTERVALS) * 0.69314718056f);

    /* Incremental Gaussian blur sigmas within each octave */
    float sig_diff[SIFT_GAUSS_LAYERS];
    sig_diff[0] = sqrtf(sigma0 * sigma0 - init_sigma * init_sigma);
    float prev = sigma0;
    for (int s = 1; s < SIFT_GAUSS_LAYERS; s++) {
        float curr = prev * k;
        sig_diff[s] = sqrtf(curr * curr - prev * prev);
        prev = curr;
    }

    pyr->num_octaves = SIFT_OCTAVES;
    int w = base->width;
    int h = base->height;

    for (int o = 0; o < SIFT_OCTAVES; o++) {
        SiftOctave *oct = &pyr->octaves[o];
        oct->width = w;
        oct->height = h;

        for (int s = 0; s < SIFT_GAUSS_LAYERS; s++) {
            oct->gauss[s] = sift_image_alloc(w, h);
        }
        for (int s = 0; s < SIFT_DOG_LAYERS; s++) {
            oct->dog[s] = sift_image_alloc(w, h);
        }
        for (int s = 0; s < SIFT_INTERVALS; s++) {
            oct->grad_mag[s] = sift_image_alloc(w, h);
            oct->grad_ori[s] = sift_image_alloc(w, h);
        }

        if (o == 0) {
            sift_gaussian_blur(base, &oct->gauss[0], sig_diff[0]);
        } else {
            downsample_2x(&pyr->octaves[o - 1].gauss[SIFT_INTERVALS], &oct->gauss[0]);
        }

        for (int s = 1; s < SIFT_GAUSS_LAYERS; s++) {
            sift_gaussian_blur(&oct->gauss[s - 1], &oct->gauss[s], sig_diff[s]);
        }
        for (int s = 0; s < SIFT_DOG_LAYERS; s++) {
            compute_dog_layer(&oct->gauss[s + 1], &oct->gauss[s], &oct->dog[s]);
        }
        for (int s = 0; s < SIFT_INTERVALS; s++) {
            compute_gradients(&oct->gauss[s + 1], &oct->grad_mag[s], &oct->grad_ori[s]);
        }

        w /= 2;
        h /= 2;
    }
}
