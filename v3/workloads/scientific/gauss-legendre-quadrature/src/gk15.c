#include "gk15.h"

/* QUADPACK DQK15 abscissae (positive half + center) and weights (full 53-bit IEEE-754) */
static const double XGK[8] = {
    0.991455371120812639206854697526329,
    0.949107912342758524526189684047851,
    0.864864423359769072789712788640926,
    0.741531185599394439863864773280788,
    0.586087235467691130294144838258730,
    0.405845151377397166906606412076961,
    0.207784955007898467600689403773245,
    0.000000000000000000000000000000000
};

static const double WGK[8] = {
    0.022935322010529224963732008058970,
    0.063092092629978553290700663189204,
    0.104790010322250183839876322541518,
    0.140653259715525918745189590510238,
    0.169004726639267902826583426598550,
    0.190350578064785409913256402421014,
    0.204432940075298892414161999234649,
    0.209482141084727828012999174891714
};

/* Embedded 7-point Gauss-Legendre weights corresponding to odd indices XGK[1, 3, 5, 7] */
static const double WG[4] = {
    0.129484966168869693270611432679082,
    0.279705391489276667901467771423780,
    0.381830050505118944950369775488975,
    0.417959183673469387755102040816327
};

double eval_integrand(IntegrandKind kind, double x) {
    switch (kind) {
        case INTEG_LORENTZIAN: {
            double d = x - 0.37;
            return 1.0 / (1.0e-4 + d * d);
        }
        case INTEG_OSCILLATORY:
            return cos(45.0 * x) * exp(-1.5 * x);
        case INTEG_ENDPOINT_SING:
            return 1.0 / sqrt(x);
        case INTEG_GIBBS_KINK:
            return fabs(x - 0.6180339887498949) * sin(12.0 * x);
        case INTEG_CHIRP:
            return sin(60.0 * x * x) * (1.0 + 0.5 * x);
        case INTEG_MULTI_GAUSS: {
            double d1 = x - 0.2;
            double d2 = x - 0.75;
            return exp(-400.0 * d1 * d1) + 2.0 * exp(-900.0 * d2 * d2);
        }
    }
    return 0.0;
}

QuadInterval gk15_eval_interval(IntegrandKind kind, double a, double b, int32_t *eval_counter) {
    double center = 0.5 * (a + b);
    double half_len = 0.5 * (b - a);
    double abs_hl = fabs(half_len);

    double fc = eval_integrand(kind, center);
    double resg = fc * WG[3];
    double resk = fc * WGK[7];
    double resabs = fabs(resk);

    double fv1[7], fv2[7];
    v128_t v_resg_acc = wasm_f64x2_splat(0.0);
    v128_t v_resk_acc = wasm_f64x2_splat(0.0);
    v128_t v_abs_acc  = wasm_f64x2_splat(0.0);

    for (int j = 0; j < 7; j++) {
        double absc = half_len * XGK[j];
        double f1 = eval_integrand(kind, center - absc);
        double f2 = eval_integrand(kind, center + absc);
        fv1[j] = f1;
        fv2[j] = f2;
        double fsum = f1 + f2;
        double fabssum = fabs(f1) + fabs(f2);

        v128_t vf = wasm_f64x2_make(fsum, fabssum);
        v128_t vw = wasm_f64x2_splat(WGK[j]);
        v128_t prod = wasm_f64x2_mul(vf, vw);
        v_resk_acc = wasm_f64x2_add(v_resk_acc, wasm_f64x2_make(wasm_f64x2_extract_lane(prod, 0), 0.0));
        v_abs_acc  = wasm_f64x2_add(v_abs_acc,  wasm_f64x2_make(wasm_f64x2_extract_lane(prod, 1), 0.0));

        if ((j & 1) == 1) {
            double wg = WG[j >> 1];
            v_resg_acc = wasm_f64x2_add(v_resg_acc, wasm_f64x2_make(wg * fsum, 0.0));
        }
    }

    resg   += wasm_f64x2_extract_lane(v_resg_acc, 0);
    resk   += wasm_f64x2_extract_lane(v_resk_acc, 0);
    resabs += wasm_f64x2_extract_lane(v_abs_acc, 0);

    double reskh = resk * 0.5;
    double resasc = WGK[7] * fabs(fc - reskh);
    for (int j = 0; j < 7; j++) {
        resasc += WGK[j] * (fabs(fv1[j] - reskh) + fabs(fv2[j] - reskh));
    }

    double result = resk * half_len;
    resabs *= abs_hl;
    resasc *= abs_hl;
    double err = fabs((resk - resg) * half_len);
    if (resasc != 0.0 && err != 0.0) {
        double ratio = 200.0 * err / resasc;
        double scaled = resasc * pow(ratio, 1.5);
        if (scaled < err) err = scaled;
    }
    if (resabs > 0.0 && err < resabs * 1.0e-14) {
        err = resabs * 1.0e-14;
    }

    *eval_counter += 15;
    QuadInterval iv = { a, b, result, err };
    return iv;
}
