#ifndef HOSEK_SKY_H
#define HOSEK_SKY_H

#include <stdint.h>

typedef struct {
    double configs[3][9];     /* RGB x 9 Hosek-Wilkie parameters (A..I) */
    double radiances[3];      /* RGB expected sky radiance multiplier Z */
    double sun_dir[3];        /* Normalized sun direction vector */
    double solar_elevation;   /* Sun elevation angle above horizon [rad] */
    double turbidity;         /* Atmospheric turbidity [1.0 .. 10.0] */
    double albedo;            /* Ground albedo [0.0 .. 1.0] */
} HosekSkyState;

void hosek_sky_init(HosekSkyState *sky, double solar_elevation, double sun_azimuth, double turbidity, double albedo);
void hosek_eval_rgb(const HosekSkyState *sky, double vx, double vy, double vz, float *out_rgb);
void hosek_eval_dome_simd4(
    const HosekSkyState *sky,
    const float *vx4,
    const float *vy4,
    const float *vz4,
    float *out_r4,
    float *out_g4,
    float *out_b4
);

#endif
