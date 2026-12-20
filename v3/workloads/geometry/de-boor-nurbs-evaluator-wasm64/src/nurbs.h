#ifndef GLORP_NURBS_H
#define GLORP_NURBS_H

#include <stdint.h>
#include <stdbool.h>

#define NURBS_MAX_DEG 4

typedef struct {
    double x, y, z;
} Vec3;

typedef struct {
    double x, y, z, w; /* Homogeneous point: (w*X, w*Y, w*Z, w) */
} Vec4;

typedef struct {
    double u, v;
} Vec2;

typedef struct {
    int p;          /* degree */
    int n;          /* max control point index (count = n + 1) */
    double *knots;  /* length n + p + 2 */
    Vec4 *ctrl;     /* length n + 1, homogeneous (w*u, w*v, 0, w) */
} NurbsCurve2D;

typedef struct {
    int p, q;       /* degrees in u and v */
    int n, m;       /* max indices in u and v (grid (n+1) x (m+1)) */
    double *U;      /* length n + p + 2 */
    double *V;      /* length m + q + 2 */
    Vec4 *ctrl;     /* row-major (n+1) x (m+1) homogeneous (w*x, w*y, w*z, w) */
} NurbsSurface;

typedef struct {
    Vec3 S;         /* position */
    Vec3 Su, Sv;    /* first partial derivatives */
    Vec3 Suu, Suv, Svv; /* second partial derivatives */
    Vec3 normal;
    double gaussian_k;
    double mean_h;
} SurfaceSample;

int nurbs_find_span(int n, int p, double u, const double *U);
void nurbs_ders_basis_funs(int i, double u, int p, int n_ders, const double *U,
                           double ders[3][NURBS_MAX_DEG + 1]);
Vec2 nurbs_eval_curve2d(const NurbsCurve2D *c, double t);
SurfaceSample nurbs_eval_surface_d2(const NurbsSurface *s, double u, double v);
bool point_in_poly_2d(double u, double v, const Vec2 *poly, int n_verts);

#endif
