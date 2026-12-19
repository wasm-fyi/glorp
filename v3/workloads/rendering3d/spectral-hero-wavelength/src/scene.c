#include "spectral.h"
#include <string.h>

void spectral_scene_build(SpectralScene* s) {
    memset(s, 0, sizeof(*s));

    // Spheres
    s->num_spheres = 4;
    // SF11 dispersive flint glass sphere
    s->spheres[0] = (Sphere){{-0.85f, 0.68f, -0.95f}, 0.68f, MAT_SELLMEIER_GLASS};
    // Airy thin-film iridescent metallic sphere
    s->spheres[1] = (Sphere){{ 0.92f, 0.56f, -1.25f}, 0.56f, MAT_THINFILM_METAL};
    // Fluorescent Stokes-shifting crystal orb
    s->spheres[2] = (Sphere){{-0.05f, 0.34f, -0.25f}, 0.34f, MAT_FLUORESCENT};
    // Gold diffusive sphere
    s->spheres[3] = (Sphere){{ 1.25f, 0.32f, -0.20f}, 0.32f, MAT_DIFFUSE_GOLD};

    // Cornell Box + overhead D65 slit light
    s->num_boxes = 7;
    s->boxes[0] = (Box){{-2.4f, -0.2f, -2.6f}, { 2.4f, 0.0f,  2.4f}, MAT_DIFFUSE_WHITE}; // Floor
    s->boxes[1] = (Box){{-2.4f,  2.8f, -2.6f}, { 2.4f, 3.0f,  2.4f}, MAT_DIFFUSE_WHITE}; // Ceiling
    s->boxes[2] = (Box){{-2.4f,  0.0f, -2.7f}, { 2.4f, 2.8f, -2.5f}, MAT_DIFFUSE_WHITE}; // Back wall
    s->boxes[3] = (Box){{-2.5f,  0.0f, -2.6f}, {-2.3f, 2.8f,  2.4f}, MAT_DIFFUSE_RED};   // Left red wall
    s->boxes[4] = (Box){{ 2.3f,  0.0f, -2.6f}, { 2.5f, 2.8f,  2.4f}, MAT_DIFFUSE_BLUE};  // Right blue wall
    s->boxes[5] = (Box){{-0.65f, 2.74f,-1.15f}, { 0.65f,2.81f,-0.55f}, MAT_LIGHT_D65};    // D65 ceiling panel
    s->boxes[6] = (Box){{-1.55f, 0.0f, -2.15f}, {-0.95f,1.25f,-1.65f}, MAT_DIFFUSE_WHITE}; // Back-left block

    s->light_min = v3(-0.65f, 2.73f, -1.15f);
    s->light_max = v3( 0.65f, 2.73f, -0.55f);

    // Triangular SF11 glass prism sitting in center-left foreground
    Vec3 p0 = v3(-0.45f, 0.02f, -1.75f);
    Vec3 p1 = v3( 0.45f, 0.02f, -1.75f);
    Vec3 p2 = v3( 0.00f, 0.02f, -1.05f);
    Vec3 q0 = v3(-0.45f, 1.35f, -1.75f);
    Vec3 q1 = v3( 0.45f, 1.35f, -1.75f);
    Vec3 q2 = v3( 0.00f, 1.35f, -1.05f);

    s->num_tris = 8;
    // Bottom & top caps
    s->prism_tris[0] = (Triangle){p0, p2, p1, MAT_SELLMEIER_GLASS};
    s->prism_tris[1] = (Triangle){q0, q1, q2, MAT_SELLMEIER_GLASS};
    // 3 rectangular prism faces (6 triangles)
    s->prism_tris[2] = (Triangle){p0, p1, q1, MAT_SELLMEIER_GLASS};
    s->prism_tris[3] = (Triangle){p0, q1, q0, MAT_SELLMEIER_GLASS};
    s->prism_tris[4] = (Triangle){p1, p2, q2, MAT_SELLMEIER_GLASS};
    s->prism_tris[5] = (Triangle){p1, q2, q1, MAT_SELLMEIER_GLASS};
    s->prism_tris[6] = (Triangle){p2, p0, q0, MAT_SELLMEIER_GLASS};
    s->prism_tris[7] = (Triangle){p2, q0, q2, MAT_SELLMEIER_GLASS};
}

HitInfo spectral_scene_trace(const SpectralScene* s, Vec3 orig, Vec3 dir, float t_max) {
    HitInfo best;
    best.hit = false;
    best.t = t_max;
    best.normal = v3(0, 1, 0);
    best.mat = MAT_DIFFUSE_WHITE;

    // Spheres
    for (int i = 0; i < s->num_spheres; ++i) {
        Sphere sp = s->spheres[i];
        Vec3 oc = vsub(orig, sp.center);
        float b = vdot(oc, dir);
        float c = vdot(oc, oc) - sp.radius * sp.radius;
        float disc = b * b - c;
        if (disc > 0.0f) {
            float sq = sqrtf(disc);
            float t = -b - sq;
            if (t <= 1e-4f) t = -b + sq;
            if (t > 1e-4f && t < best.t) {
                best.hit = true;
                best.t = t;
                best.pos = vadd(orig, vscale(dir, t));
                best.normal = vnorm(vsub(best.pos, sp.center));
                best.mat = sp.mat;
            }
        }
    }

    // Boxes
    Vec3 inv_d = v3(
        fabsf(dir.x) > 1e-7f ? 1.0f / dir.x : 1e7f,
        fabsf(dir.y) > 1e-7f ? 1.0f / dir.y : 1e7f,
        fabsf(dir.z) > 1e-7f ? 1.0f / dir.z : 1e7f
    );
    for (int i = 0; i < s->num_boxes; ++i) {
        Box bx = s->boxes[i];
        v128_t vo = wasm_f32x4_make(orig.x, orig.y, orig.z, 0.0f);
        v128_t vi = wasm_f32x4_make(inv_d.x, inv_d.y, inv_d.z, 0.0f);
        v128_t t1 = wasm_f32x4_mul(wasm_f32x4_sub(wasm_f32x4_make(bx.bmin.x, bx.bmin.y, bx.bmin.z, 0.0f), vo), vi);
        v128_t t2 = wasm_f32x4_mul(wasm_f32x4_sub(wasm_f32x4_make(bx.bmax.x, bx.bmax.y, bx.bmax.z, 0.0f), vo), vi);
        v128_t tlo = wasm_f32x4_relaxed_min(t1, t2);
        v128_t thi = wasm_f32x4_relaxed_max(t1, t2);
        float lo[4], hi[4];
        wasm_v128_store(lo, tlo);
        wasm_v128_store(hi, thi);

        float tmin = 1e-4f, tmax = best.t;
        int ax = 0;
        float sgn = 1.0f;
        for (int a = 0; a < 3; ++a) {
            if (lo[a] > tmin) {
                tmin = lo[a];
                ax = a;
                float da = (a == 0) ? dir.x : ((a == 1) ? dir.y : dir.z);
                sgn = (da >= 0.0f) ? -1.0f : 1.0f;
            }
            if (hi[a] < tmax) tmax = hi[a];
        }
        if (tmin <= tmax && tmin > 1e-4f && tmin < best.t) {
            best.hit = true;
            best.t = tmin;
            best.pos = vadd(orig, vscale(dir, tmin));
            best.normal = (ax == 0) ? v3(sgn, 0, 0) : ((ax == 1) ? v3(0, sgn, 0) : v3(0, 0, sgn));
            best.mat = bx.mat;
        }
    }

    // Triangular prism
    for (int i = 0; i < s->num_tris; ++i) {
        Triangle tr = s->prism_tris[i];
        Vec3 e1 = vsub(tr.v1, tr.v0);
        Vec3 e2 = vsub(tr.v2, tr.v0);
        Vec3 pvec = vcross(dir, e2);
        float det = vdot(e1, pvec);
        if (fabsf(det) < 1e-6f) continue;
        float inv_det = 1.0f / det;
        Vec3 tvec = vsub(orig, tr.v0);
        float u = vdot(tvec, pvec) * inv_det;
        if (u < 0.0f || u > 1.0f) continue;
        Vec3 qvec = vcross(tvec, e1);
        float v = vdot(dir, qvec) * inv_det;
        if (v < 0.0f || u + v > 1.0f) continue;
        float t = vdot(e2, qvec) * inv_det;
        if (t > 1e-4f && t < best.t) {
            best.hit = true;
            best.t = t;
            best.pos = vadd(orig, vscale(dir, t));
            best.normal = vnorm(vcross(e1, e2));
            best.mat = tr.mat;
        }
    }

    return best;
}
