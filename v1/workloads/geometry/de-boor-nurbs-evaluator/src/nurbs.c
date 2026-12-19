#include "nurbs.h"
#include "glorp_shim.h"
#include <math.h>

static inline Vec3 v3_sub(Vec3 a, Vec3 b) {
    return (Vec3){ a.x - b.x, a.y - b.y, a.z - b.z };
}

static inline Vec3 v3_cross(Vec3 a, Vec3 b) {
    return (Vec3){
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    };
}

static inline double v3_dot(Vec3 a, Vec3 b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

/* Piegl & Tiller Algorithm A2.1: binary search for clamped knot span */
int nurbs_find_span(int n, int p, double u, const double *U) {
    if (u >= U[n + 1]) return n;
    if (u <= U[p]) return p;
    int low = p;
    int high = n + 1;
    int mid = (low + high) / 2;
    while (u < U[mid] || u >= U[mid + 1]) {
        if (u < U[mid]) {
            high = mid;
        } else {
            low = mid;
        }
        mid = (low + high) / 2;
    }
    return mid;
}

/* Piegl & Tiller Algorithm A2.3: non-zero B-spline basis functions and derivatives up to n_ders (<= 2) */
void nurbs_ders_basis_funs(int i, double u, int p, int n_ders, const double *U,
                           double ders[3][NURBS_MAX_DEG + 1]) {
    double ndu[NURBS_MAX_DEG + 1][NURBS_MAX_DEG + 1];
    double left[NURBS_MAX_DEG + 1];
    double right[NURBS_MAX_DEG + 1];
    double a[2][NURBS_MAX_DEG + 1];

    ndu[0][0] = 1.0;
    for (int j = 1; j <= p; j++) {
        left[j] = u - U[i + 1 - j];
        right[j] = U[i + j] - u;
        double saved = 0.0;
        for (int r = 0; r < j; r++) {
            ndu[j][r] = right[r + 1] + left[j - r];
            double temp = ndu[r][j - 1] / ndu[j][r];
            ndu[r][j] = saved + right[r + 1] * temp;
            saved = left[j - r] * temp;
        }
        ndu[j][j] = saved;
    }

    for (int j = 0; j <= p; j++) {
        ders[0][j] = ndu[j][p];
    }

    for (int r = 0; r <= p; r++) {
        int s1 = 0, s2 = 1;
        a[0][0] = 1.0;
        for (int k = 1; k <= n_ders; k++) {
            double d = 0.0;
            int rk = r - k;
            int pk = p - k;
            if (r >= k) {
                a[s2][0] = a[s1][0] / ndu[pk + 1][rk];
                d = a[s2][0] * ndu[rk][pk];
            }
            int j1 = (rk >= -1) ? 1 : -rk;
            int j2 = (r - 1 <= pk) ? (k - 1) : (p - r);
            for (int j = j1; j <= j2; j++) {
                a[s2][j] = (a[s1][j] - a[s1][j - 1]) / ndu[pk + 1][rk + j];
                d += a[s2][j] * ndu[rk + j][pk];
            }
            if (r <= pk) {
                a[s2][k] = -a[s1][k - 1] / ndu[pk + 1][r];
                d += a[s2][k] * ndu[r][pk];
            }
            ders[k][r] = d;
            int tmp = s1; s1 = s2; s2 = tmp;
        }
    }

    int r_mul = p;
    for (int k = 1; k <= n_ders; k++) {
        for (int j = 0; j <= p; j++) {
            ders[k][j] *= (double)r_mul;
        }
        r_mul *= (p - k);
    }
}

Vec2 nurbs_eval_curve2d(const NurbsCurve2D *c, double t) {
    double ders[3][NURBS_MAX_DEG + 1];
    int span = nurbs_find_span(c->n, c->p, t, c->knots);
    nurbs_ders_basis_funs(span, t, c->p, 0, c->knots, ders);

    double hx = 0.0, hy = 0.0, hw = 0.0;
    for (int j = 0; j <= c->p; j++) {
        Vec4 cp = c->ctrl[span - c->p + j];
        double N = ders[0][j];
        hx += N * cp.x;
        hy += N * cp.y;
        hw += N * cp.w;
    }
    double inv_w = (hw != 0.0) ? (1.0 / hw) : 0.0;
    return (Vec2){ hx * inv_w, hy * inv_w };
}

static const double BINOM[3][3] = {
    { 1.0, 0.0, 0.0 },
    { 1.0, 1.0, 0.0 },
    { 1.0, 2.0, 1.0 }
};

/* Piegl & Tiller Algorithms A3.6 + A4.4: rational NURBS surface point + partials up to order 2 */
SurfaceSample nurbs_eval_surface_d2(const NurbsSurface *s, double u, double v) {
    double Nu[3][NURBS_MAX_DEG + 1];
    double Nv[3][NURBS_MAX_DEG + 1];

    int uspan = nurbs_find_span(s->n, s->p, u, s->U);
    int vspan = nurbs_find_span(s->m, s->q, v, s->V);
    int du = (s->p < 2) ? s->p : 2;
    int dv = (s->q < 2) ? s->q : 2;

    for (int k = 0; k <= 2; k++) {
        for (int j = 0; j <= NURBS_MAX_DEG; j++) {
            Nu[k][j] = 0.0;
            Nv[k][j] = 0.0;
        }
    }
    nurbs_ders_basis_funs(uspan, u, s->p, du, s->U, Nu);
    nurbs_ders_basis_funs(vspan, v, s->q, dv, s->V, Nv);

    Vec3 Aders[3][3];
    double wders[3][3];
    for (int k = 0; k <= 2; k++) {
        for (int l = 0; l <= 2; l++) {
            Aders[k][l] = (Vec3){ 0.0, 0.0, 0.0 };
            wders[k][l] = 0.0;
        }
    }

    int stride = s->m + 1;
    for (int k = 0; k <= du; k++) {
        Vec4 temp[NURBS_MAX_DEG + 1];
        for (int l = 0; l <= s->q; l++) {
            Vec4 acc = { 0.0, 0.0, 0.0, 0.0 };
            for (int r = 0; r <= s->p; r++) {
                Vec4 cp = s->ctrl[(uspan - s->p + r) * stride + (vspan - s->q + l)];
                double b = Nu[k][r];
                acc.x += b * cp.x;
                acc.y += b * cp.y;
                acc.z += b * cp.z;
                acc.w += b * cp.w;
            }
            temp[l] = acc;
        }
        int dd = (2 - k < dv) ? (2 - k) : dv;
        for (int l = 0; l <= dd; l++) {
            Vec3 av = { 0.0, 0.0, 0.0 };
            double wv = 0.0;
            for (int r = 0; r <= s->q; r++) {
                double b = Nv[l][r];
                av.x += b * temp[r].x;
                av.y += b * temp[r].y;
                av.z += b * temp[r].z;
                wv += b * temp[r].w;
            }
            Aders[k][l] = av;
            wders[k][l] = wv;
        }
    }

    /* Rational Leibniz quotient rule for SKL[k][l], k + l <= 2 */
    Vec3 SKL[3][3];
    double inv_w0 = 1.0 / wders[0][0];
    for (int k = 0; k <= 2; k++) {
        for (int l = 0; l <= 2 - k; l++) {
            Vec3 v_acc = Aders[k][l];
            for (int j = 1; j <= l; j++) {
                double c = BINOM[l][j] * wders[0][j];
                v_acc.x -= c * SKL[k][l - j].x;
                v_acc.y -= c * SKL[k][l - j].y;
                v_acc.z -= c * SKL[k][l - j].z;
            }
            for (int i = 1; i <= k; i++) {
                double c = BINOM[k][i] * wders[i][0];
                v_acc.x -= c * SKL[k - i][l].x;
                v_acc.y -= c * SKL[k - i][l].y;
                v_acc.z -= c * SKL[k - i][l].z;
                Vec3 v2 = { 0.0, 0.0, 0.0 };
                for (int j = 1; j <= l; j++) {
                    double c2 = BINOM[l][j] * wders[i][j];
                    v2.x += c2 * SKL[k - i][l - j].x;
                    v2.y += c2 * SKL[k - i][l - j].y;
                    v2.z += c2 * SKL[k - i][l - j].z;
                }
                double bk = BINOM[k][i];
                v_acc.x -= bk * v2.x;
                v_acc.y -= bk * v2.y;
                v_acc.z -= bk * v2.z;
            }
            SKL[k][l] = (Vec3){ v_acc.x * inv_w0, v_acc.y * inv_w0, v_acc.z * inv_w0 };
        }
    }

    SurfaceSample out;
    out.S = SKL[0][0];
    out.Su = SKL[1][0];
    out.Sv = SKL[0][1];
    out.Suu = SKL[2][0];
    out.Suv = SKL[1][1];
    out.Svv = SKL[0][2];

    Vec3 nrm = v3_cross(out.Su, out.Sv);
    double nlen = sqrt(v3_dot(nrm, nrm));
    if (nlen > 1e-12) {
        double inv_n = 1.0 / nlen;
        out.normal = (Vec3){ nrm.x * inv_n, nrm.y * inv_n, nrm.z * inv_n };
    } else {
        out.normal = (Vec3){ 0.0, 0.0, 1.0 };
    }

    double E = v3_dot(out.Su, out.Su);
    double F = v3_dot(out.Su, out.Sv);
    double G = v3_dot(out.Sv, out.Sv);
    double denom = E * G - F * F;
    if (fabs(denom) > 1e-12) {
        double L = v3_dot(out.Suu, out.normal);
        double M = v3_dot(out.Suv, out.normal);
        double N = v3_dot(out.Svv, out.normal);
        out.gaussian_k = (L * N - M * M) / denom;
        out.mean_h = (E * N - 2.0 * F * M + G * L) / (2.0 * denom);
    } else {
        out.gaussian_k = 0.0;
        out.mean_h = 0.0;
    }

    (void)v3_sub;
    return out;
}

bool point_in_poly_2d(double u, double v, const Vec2 *poly, int n_verts) {
    bool inside = false;
    for (int i = 0, j = n_verts - 1; i < n_verts; j = i++) {
        double xi = poly[i].u, yi = poly[i].v;
        double xj = poly[j].u, yj = poly[j].v;
        bool intersect = ((yi > v) != (yj > v)) &&
                         (u < (xj - xi) * (v - yi) / ((yj - yi) + 1e-30) + xi);
        if (intersect) inside = !inside;
    }
    return inside;
}
