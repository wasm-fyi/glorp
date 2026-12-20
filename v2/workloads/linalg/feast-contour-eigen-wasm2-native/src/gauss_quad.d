module gauss_quad;

import complex_math;

extern(C) @nogc nothrow:

// 8-point Gauss-Legendre nodes and weights on [-1, 1]
immutable double[8] GL8_NODES = [
    -0.96028985649753623168,
    -0.79666647741362673959,
    -0.52553240991632898582,
    -0.18343464249564980494,
     0.18343464249564980494,
     0.52553240991632898582,
     0.79666647741362673959,
     0.96028985649753623168
];

immutable double[8] GL8_WEIGHTS = [
    0.10122853629037625915,
    0.22238103445337447054,
    0.31370664587788728734,
    0.36268378337836198297,
    0.36268378337836198297,
    0.31370664587788728734,
    0.22238103445337447054,
    0.10122853629037625915
];

// 16-point Gauss-Legendre nodes and weights on [-1, 1]
immutable double[16] GL16_NODES = [
    -0.98940093499164993260,
    -0.94457502307323257608,
    -0.86563120238783174388,
    -0.75540440835500303390,
    -0.61787624440264374845,
    -0.45801677765722738634,
    -0.28160355077925891323,
    -0.09501250983763744019,
     0.09501250983763744019,
     0.28160355077925891323,
     0.45801677765722738634,
     0.61787624440264374845,
     0.75540440835500303390,
     0.86563120238783174388,
     0.94457502307323257608,
     0.98940093499164993260
];

immutable double[16] GL16_WEIGHTS = [
    0.02715245941175409485,
    0.06225352393864789286,
    0.09515851168249278481,
    0.12462897125553387205,
    0.14959598881657673208,
    0.16915651939500253819,
    0.18260341504492358887,
    0.18945061045506849629,
    0.18945061045506849629,
    0.18260341504492358887,
    0.16915651939500253819,
    0.14959598881657673208,
    0.12462897125553387205,
    0.09515851168249278481,
    0.06225352393864789286,
    0.02715245941175409485
];

struct ContourPoint {
    C64 z;
    C64 w;
}

// Build upper half-ellipse contour nodes and complex quadrature weights for interval [emin, emax]
int build_contour(double emin, double emax, double ellip_ratio, int n_pts, ContourPoint* pts) {
    double center = 0.5 * (emin + emax);
    double rx = 0.5 * (emax - emin);
    double ry = ellip_ratio * rx;

    const(double)* nodes = (n_pts == 16) ? GL16_NODES.ptr : GL8_NODES.ptr;
    const(double)* weights = (n_pts == 16) ? GL16_WEIGHTS.ptr : GL8_WEIGHTS.ptr;
    int count = (n_pts == 16) ? 16 : 8;

    for (int k = 0; k < count; k++) {
        double theta = HALF_PI * (1.0 + nodes[k]);
        double s, c;
        dsincos(theta, &s, &c);
        pts[k].z = C64(center + rx * c, ry * s);
        // Combined weight factor so Re(sum_k w_k * Y_k) == (1/(2*pi*i)) * oint Y(z) dz
        pts[k].w = C64(0.5 * weights[k] * ry * c, 0.5 * weights[k] * rx * s);
    }
    return count;
}
