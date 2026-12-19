module fft;

import math_util;

const int N1D = 1024;
const int LOG_N1D = 10;
const int N2D = 64;
const int LOG_N2D = 6;

double[N1D] tw_cos_1d;
double[N1D] tw_sin_1d;
int[N1D] bitrev_1d;

double[N2D] tw_cos_2d;
double[N2D] tw_sin_2d;
int[N2D] bitrev_2d;

double[N2D] row_re;
double[N2D] row_im;

fn void init_tables() {
    for (int i = 0; i < N1D; i++) {
        int r = 0;
        int x = i;
        for (int b = 0; b < LOG_N1D; b++) {
            r = (r << 1) | (x & 1);
            x >>= 1;
        }
        bitrev_1d[i] = r;
        double ang = -math_util::TWO_PI * (double)i / (double)N1D;
        tw_cos_1d[i] = math_util::cos_d(ang);
        tw_sin_1d[i] = math_util::sin_d(ang);
    }

    for (int i = 0; i < N2D; i++) {
        int r = 0;
        int x = i;
        for (int b = 0; b < LOG_N2D; b++) {
            r = (r << 1) | (x & 1);
            x >>= 1;
        }
        bitrev_2d[i] = r;
        double ang = -math_util::TWO_PI * (double)i / (double)N2D;
        tw_cos_2d[i] = math_util::cos_d(ang);
        tw_sin_2d[i] = math_util::sin_d(ang);
    }
}

fn void fft_core(double* re, double* im, int n, int* bitrev, double* tw_c, double* tw_s, int inverse) {
    for (int i = 0; i < n; i++) {
        int j = bitrev[i];
        if (i < j) {
            double tr = re[i];
            double ti = im[i];
            re[i] = re[j];
            im[i] = im[j];
            re[j] = tr;
            im[j] = ti;
        }
    }

    double sign_s = inverse != 0 ? -1.0 : 1.0;

    for (int len = 2; len <= n; len <<= 1) {
        int half = len >> 1;
        int step = n / len;
        for (int start = 0; start < n; start += len) {
            for (int k = 0; k < half; k++) {
                int tw_idx = k * step;
                double wr = tw_c[tw_idx];
                double wi = tw_s[tw_idx] * sign_s;

                int i0 = start + k;
                int i1 = i0 + half;

                double ur = re[i0];
                double ui = im[i0];
                double vr = re[i1];
                double vi = im[i1];

                // Complex product W * V using double[<2>] SIMD vectorization
                double[<2>] w_vec = { wr, wr };
                double[<2>] v_vec = { vr, vi };
                double[<2>] w_sw = { -wi, wi };
                double[<2>] v_sw = { vi, vr };
                double[<2>] t_vec = w_vec * v_vec + w_sw * v_sw;

                double[<2>] u_vec = { ur, ui };
                double[<2>] out0 = u_vec + t_vec;
                double[<2>] out1 = u_vec - t_vec;

                re[i0] = out0[0];
                im[i0] = out0[1];
                re[i1] = out1[0];
                im[i1] = out1[1];
            }
        }
    }

    if (inverse != 0) {
        double inv_n = 1.0 / (double)n;
        double[<2>] scale = { inv_n, inv_n };
        for (int i = 0; i < n; i += 2) {
            double[<2>] rv = { re[i], re[i + 1] };
            double[<2>] iv = { im[i], im[i + 1] };
            rv *= scale;
            iv *= scale;
            re[i] = rv[0];
            re[i + 1] = rv[1];
            im[i] = iv[0];
            im[i + 1] = iv[1];
        }
    }
}

fn void fft1d(double* re, double* im, int inverse) {
    fft_core(re, im, N1D, &bitrev_1d[0], &tw_cos_1d[0], &tw_sin_1d[0], inverse);
}

fn void fft2d(double* re, double* im, int inverse) {
    // Transform rows
    for (int y = 0; y < N2D; y++) {
        int off = y * N2D;
        fft_core(&re[off], &im[off], N2D, &bitrev_2d[0], &tw_cos_2d[0], &tw_sin_2d[0], inverse);
    }
    // Transform columns
    for (int x = 0; x < N2D; x++) {
        for (int y = 0; y < N2D; y++) {
            int idx = y * N2D + x;
            row_re[y] = re[idx];
            row_im[y] = im[idx];
        }
        fft_core(&row_re[0], &row_im[0], N2D, &bitrev_2d[0], &tw_cos_2d[0], &tw_sin_2d[0], inverse);
        for (int y = 0; y < N2D; y++) {
            int idx = y * N2D + x;
            re[idx] = row_re[y];
            im[idx] = row_im[y];
        }
    }
}
