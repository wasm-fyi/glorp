#ifndef GJK_EPA_HPP
#define GJK_EPA_HPP

#include "shapes.hpp"

struct GJKSimplex {
    Vec3 pts[4];
    int32_t size;
};

struct EPAResult {
    bool intersecting;
    Vec3 normal;
    double depth;
    int32_t epa_iters;
    int32_t polytope_faces;
};

bool gjk_intersect(const ConvexShape &a, const ConvexShape &b, GJKSimplex *out_simplex);
EPAResult solve_gjk_epa(const ConvexShape &a, const ConvexShape &b);

#endif
