#ifndef BDPT_BSDF_H
#define BDPT_BSDF_H

#include "scene.h"

typedef enum {
    TRANSPORT_RADIANCE = 0,
    TRANSPORT_IMPORTANCE = 1
} TransportMode;

typedef struct {
    Vec3 wi;
    Vec3 f;
    float pdf;
    bool is_delta;
    bool valid;
} BsdfSample;

bool bsdf_is_delta(const Material *m);
Vec3 bsdf_eval(const Material *m, Vec3 pos, Vec3 ns, Vec3 wo, Vec3 wi);
float bsdf_pdf(const Material *m, Vec3 ns, Vec3 wo, Vec3 wi);
BsdfSample bsdf_sample(const Material *m, Vec3 pos, Vec3 ns, Vec3 wo, float u1, float u2, float u3, TransportMode mode);

#endif /* BDPT_BSDF_H */
