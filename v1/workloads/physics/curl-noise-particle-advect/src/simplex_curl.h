#ifndef SIMPLEX_CURL_H
#define SIMPLEX_CURL_H

typedef struct {
    double x;
    double y;
    double z;
} Vec3d;

/* Evaluates 3D Simplex noise value and its exact analytic gradient (dx, dy, dz). */
double simplex3d_grad(double x, double y, double z, Vec3d *out_grad);

/* Evaluates Bridson-style divergence-free 2-octave curl-noise velocity at (x, y, z, t). */
Vec3d curl_noise_velocity(double x, double y, double z, double t);

#endif /* SIMPLEX_CURL_H */
