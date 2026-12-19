#include "grasp.h"
#include <math.h>
#include <string.h>

static Vec3 vec3_sub(Vec3 a, Vec3 b) {
    return (Vec3){a.x - b.x, a.y - b.y, a.z - b.z};
}

static Vec3 vec3_cross(Vec3 a, Vec3 b) {
    return (Vec3){
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    };
}

static double vec3_dot(Vec3 a, Vec3 b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

static Vec3 vec3_norm(Vec3 v) {
    double l = sqrt(vec3_dot(v, v));
    if (l < 1e-12) return (Vec3){0.0, 0.0, 1.0};
    double inv = 1.0 / l;
    return (Vec3){v.x * inv, v.y * inv, v.z * inv};
}

static void build_tangent_basis(Vec3 n, Vec3 *t1, Vec3 *t2) {
    Vec3 up = (fabs(n.z) < 0.9) ? (Vec3){0.0, 0.0, 1.0} : (Vec3){1.0, 0.0, 0.0};
    *t1 = vec3_norm(vec3_cross(up, n));
    *t2 = vec3_norm(vec3_cross(n, *t1));
}

GraspEvalResult eval_ferrari_canny(const ContactPoint *contacts, int32_t num_contacts,
                                   Vec3 com, double mu, int32_t cone_edges, double torque_scale) {
    GraspEvalResult res;
    memset(&res, 0, sizeof(res));

    Vec6 wrenches[MAX_WRENCHES];
    int32_t nw = 0;
    const double two_pi = 6.28318530717958647692;
    double inv_lambda = (torque_scale > 1e-9) ? (1.0 / torque_scale) : 1.0;

    for (int32_t c = 0; c < num_contacts && nw + cone_edges <= MAX_WRENCHES; c++) {
        Vec3 n = vec3_norm(contacts[c].normal);
        Vec3 t1, t2;
        build_tangent_basis(n, &t1, &t2);
        Vec3 r = vec3_sub(contacts[c].pos, com);

        for (int32_t e = 0; e < cone_edges; e++) {
            double ang = two_pi * (double)e / (double)cone_edges;
            double ca = cos(ang);
            double sa = sin(ang);
            Vec3 f = {
                n.x + mu * (ca * t1.x + sa * t2.x),
                n.y + mu * (ca * t1.y + sa * t2.y),
                n.z + mu * (ca * t1.z + sa * t2.z)
            };
            Vec3 tau = vec3_cross(r, f);
            wrenches[nw].v[0] = f.x;
            wrenches[nw].v[1] = f.y;
            wrenches[nw].v[2] = f.z;
            wrenches[nw].v[3] = tau.x * inv_lambda;
            wrenches[nw].v[4] = tau.y * inv_lambda;
            wrenches[nw].v[5] = tau.z * inv_lambda;
            nw++;
        }
    }

    Hull6D hull;
    hull.facets = (Facet6D *)glorp_malloc(MAX_FACETS * sizeof(Facet6D));
    if (!hull.facets) return res;

    if (!hull6d_build(&hull, wrenches, nw)) {
        glorp_free(hull.facets);
        return res;
    }

    res.active_facets = hull.active_facets;
    res.total_facets = hull.num_facets;

    double max_off = -1e30;
    double sum_neg_off = 0.0;
    int32_t count_active = 0;
    for (int32_t i = 0; i < hull.num_facets; i++) {
        if (!hull.facets[i].active) continue;
        double off = hull.facets[i].offset;
        if (off > max_off) max_off = off;
        sum_neg_off += (-off);
        count_active++;
    }

    if (count_active > 0 && max_off < -1e-7) {
        res.force_closure = 1;
        res.gws_radius = -max_off;
        res.min_margin = -max_off;
        res.avg_margin = sum_neg_off / (double)count_active;
    } else {
        res.force_closure = 0;
        res.gws_radius = 0.0;
        res.min_margin = -max_off;
        res.avg_margin = (count_active > 0) ? (sum_neg_off / (double)count_active) : 0.0;
    }

    glorp_free(hull.facets);
    return res;
}
