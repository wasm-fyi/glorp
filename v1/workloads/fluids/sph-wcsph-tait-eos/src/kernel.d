module kernel;

extern (C) @nogc nothrow:

void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

void* memset(void* dst, int val, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte v = cast(ubyte)val;
    for (size_t i = 0; i < n; i++) d[i] = v;
    return dst;
}

enum double PI = 3.14159265358979323846;
enum int KERNEL_LUT_SIZE = 256;

double fabs_d(double x) {
    return x < 0.0 ? -x : x;
}

double fmax_d(double a, double b) {
    return a > b ? a : b;
}

double fmin_d(double a, double b) {
    return a < b ? a : b;
}

double clamp_d(double x, double lo, double hi) {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

double sqrt_d(double x) {
    if (x <= 0.0) return 0.0;
    ulong bits = *cast(ulong*)&x;
    ulong guess_bits = (bits >> 1) + 0x1ff8000000000000UL;
    double y = *cast(double*)&guess_bits;
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    return y;
}

struct CubicSplineLut {
    double h;
    double inv_h;
    double[KERNEL_LUT_SIZE + 1] w_tab;
    double[KERNEL_LUT_SIZE + 1] dw_r_tab; // (1/r) * dW/dr (non-positive for q in (0,2))
}

void init_kernel_lut(CubicSplineLut* lut, double h) {
    lut.h = h;
    lut.inv_h = 1.0 / h;
    double sigma = 10.0 / (7.0 * PI * h * h);
    double inv_h2 = 1.0 / (h * h);

    for (int i = 0; i <= KERNEL_LUT_SIZE; i++) {
        double q = 2.0 * (cast(double)i) / (cast(double)KERNEL_LUT_SIZE);
        double w = 0.0;
        double dw_dq = 0.0;
        if (q < 1.0) {
            w = sigma * (1.0 - 1.5 * q * q + 0.75 * q * q * q);
            dw_dq = sigma * (-3.0 * q + 2.25 * q * q);
        } else if (q < 2.0) {
            double t = 2.0 - q;
            w = sigma * 0.25 * t * t * t;
            dw_dq = sigma * (-0.75 * t * t);
        }
        lut.w_tab[i] = w;
        if (q < 1e-9) {
            // lim_{q->0} (1/(h^2 q)) dW/dq = -3 * sigma / h^2
            lut.dw_r_tab[i] = -3.0 * sigma * inv_h2;
        } else {
            lut.dw_r_tab[i] = (dw_dq / q) * inv_h2;
        }
    }
}

void eval_kernel_lut(const CubicSplineLut* lut, double r, double* out_w, double* out_dw_r) {
    double q = r * lut.inv_h;
    if (q >= 2.0) {
        *out_w = 0.0;
        *out_dw_r = 0.0;
        return;
    }
    double fidx = q * 0.5 * cast(double)KERNEL_LUT_SIZE;
    int i0 = cast(int)fidx;
    if (i0 >= KERNEL_LUT_SIZE) i0 = KERNEL_LUT_SIZE - 1;
    double frac = fidx - cast(double)i0;
    *out_w = (1.0 - frac) * lut.w_tab[i0] + frac * lut.w_tab[i0 + 1];
    *out_dw_r = (1.0 - frac) * lut.dw_r_tab[i0] + frac * lut.dw_r_tab[i0 + 1];
}
