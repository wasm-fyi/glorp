#ifndef GJK_EPA_H
#define GJK_EPA_H

#include "trajopt_types.h"

/* Broadphase AABB lower-bound distance between swept link hull conv(A0 U A1) and obstacle B */
double swept_aabb_min_dist(const ConvexPolytope *a0, const ConvexPolytope *a1,
                           const ConvexPolytope *obs);

/* Exact 3D continuous swept-volume GJK signed distance + EPA penetration depth */
void gjk_epa_swept_distance(const ConvexPolytope *a0,
                            const ConvexPolytope *a1,
                            const ConvexPolytope *obs,
                            GjkSweptResult *out,
                            int32_t *gjk_counter,
                            int32_t *epa_counter);

#endif /* GJK_EPA_H */
