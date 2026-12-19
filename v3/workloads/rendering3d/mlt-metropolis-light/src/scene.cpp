#include "scene.hpp"

namespace mlt {

void build_keyhole_caustic_scene(Scene* s) {
    s->num_mats = 8;
    // 0: Neutral warm plaster walls
    s->mats[0] = {MatType::Diffuse, Vec3(0.76f, 0.74f, 0.70f), Vec3(), 1.0f, 1.0f};
    // 1: Crimson left wall
    s->mats[1] = {MatType::Diffuse, Vec3(0.78f, 0.16f, 0.14f), Vec3(), 1.0f, 1.0f};
    // 2: Teal right wall
    s->mats[2] = {MatType::Diffuse, Vec3(0.14f, 0.62f, 0.56f), Vec3(), 1.0f, 1.0f};
    // 3: Dark slate baffle wall (with narrow keyhole slit)
    s->mats[3] = {MatType::Diffuse, Vec3(0.22f, 0.24f, 0.28f), Vec3(), 1.0f, 1.0f};
    // 4: Crown glass refractive sphere (caustic generator, IOR = 1.52)
    s->mats[4] = {MatType::Dielectric, Vec3(0.96f, 0.99f, 1.00f), Vec3(), 1.52f, 0.0f};
    // 5: Brushed gold glossy mirror pedestal / reflector
    s->mats[5] = {MatType::Conductor, Vec3(0.96f, 0.76f, 0.36f), Vec3(), 1.0f, 0.06f};
    // 6: Bright warm chamber area light
    s->mats[6] = {MatType::Emissive, Vec3(1.0f, 1.0f, 1.0f), Vec3(46.0f, 38.0f, 28.0f), 1.0f, 1.0f};
    // 7: Secondary overhead soft fill strip
    s->mats[7] = {MatType::Emissive, Vec3(1.0f, 1.0f, 1.0f), Vec3(1.8f, 2.2f, 3.0f), 1.0f, 1.0f};

    uint32_t nb = 0;
    // Outer Cornell-like chamber: x in [-2.2, 2.2], y in [0, 3.0], z in [-3.2, 2.5]
    // Floor
    s->boxes[nb++] = {Vec3(-2.3f, -0.2f, -3.3f), Vec3(2.3f, 0.0f, 2.6f), 0};
    // Ceiling
    s->boxes[nb++] = {Vec3(-2.3f, 3.0f, -3.3f), Vec3(2.3f, 3.2f, 2.6f), 0};
    // Back wall
    s->boxes[nb++] = {Vec3(-2.3f, 0.0f, -3.3f), Vec3(2.3f, 3.0f, -3.1f), 0};
    // Left red wall
    s->boxes[nb++] = {Vec3(-2.3f, 0.0f, -3.3f), Vec3(-2.1f, 3.0f, 2.6f), 1};
    // Right teal wall
    s->boxes[nb++] = {Vec3(2.1f, 0.0f, -3.3f), Vec3(2.3f, 3.0f, 2.6f), 2};

    // Baffle partition at z in [-1.55, -1.40] with a narrow vertical keyhole slit x in [-0.22, 0.22], y in [0.45, 2.15]
    // Left baffle
    s->boxes[nb++] = {Vec3(-2.1f, 0.0f, -1.55f), Vec3(-0.22f, 3.0f, -1.40f), 3};
    // Right baffle
    s->boxes[nb++] = {Vec3(0.22f, 0.0f, -1.55f), Vec3(2.1f, 3.0f, -1.40f), 3};
    // Bottom sill of slit
    s->boxes[nb++] = {Vec3(-0.22f, 0.0f, -1.55f), Vec3(0.22f, 0.45f, -1.40f), 3};
    // Top lintel of slit
    s->boxes[nb++] = {Vec3(-0.22f, 2.15f, -1.55f), Vec3(0.22f, 3.0f, -1.40f), 3};

    // Glossy gold reflector slab angled/placed on floor in front of slit
    s->boxes[nb++] = {Vec3(-1.35f, 0.0f, -0.95f), Vec3(-0.45f, 0.28f, -0.05f), 5};
    // Diffuse pedestal under glass sphere
    s->boxes[nb++] = {Vec3(0.20f, 0.0f, -0.60f), Vec3(1.10f, 0.35f, 0.30f), 0};

    // Primary area light tucked behind the baffle inside the hidden rear chamber
    s->light_min = Vec3(-0.55f, 1.55f, -2.55f);
    s->light_max = Vec3(0.55f, 2.45f, -2.35f);
    s->light_mat_id = 6;
    s->boxes[nb++] = {s->light_min, s->light_max, 6};

    // Weak ceiling ambient strip in front chamber for baseline visibility
    s->boxes[nb++] = {Vec3(-0.6f, 2.94f, -0.4f), Vec3(0.6f, 3.0f, 0.4f), 7};

    s->num_boxes = nb;

    // Spheres: refractive caustic lens in front of slit + mirror orb
    uint32_t ns = 0;
    s->spheres[ns++] = {Vec3(0.65f, 0.92f, -0.15f), 0.57f, 4};  // Glass sphere
    s->spheres[ns++] = {Vec3(-0.90f, 0.72f, -0.50f), 0.44f, 5}; // Gold metal orb
    s->spheres[ns++] = {Vec3(-0.12f, 0.32f, 0.65f), 0.32f, 4};  // Small caustic marble
    s->num_spheres = ns;
}

static inline void compute_box_normal(const BoxPrim& b, const Vec3& p, Vec3* out_n) {
    const float eps = 1e-3f;
    if (fabsf(p.x - b.bmin.x) < eps) { *out_n = Vec3(-1.0f, 0.0f, 0.0f); return; }
    if (fabsf(p.x - b.bmax.x) < eps) { *out_n = Vec3( 1.0f, 0.0f, 0.0f); return; }
    if (fabsf(p.y - b.bmin.y) < eps) { *out_n = Vec3(0.0f, -1.0f, 0.0f); return; }
    if (fabsf(p.y - b.bmax.y) < eps) { *out_n = Vec3(0.0f,  1.0f, 0.0f); return; }
    if (fabsf(p.z - b.bmin.z) < eps) { *out_n = Vec3(0.0f, 0.0f, -1.0f); return; }
    *out_n = Vec3(0.0f, 0.0f, 1.0f);
}

HitInfo intersect_scene(const Scene& scene, const Ray& ray, float tmax) {
    HitInfo best{};
    best.hit = false;
    best.t = tmax;

    // Test boxes in 4-wide relaxed-SIMD batches
    for (uint32_t base = 0; base < scene.num_boxes; base += 4) {
        float minx[4], miny[4], minz[4], maxx[4], maxy[4], maxz[4];
        for (uint32_t k = 0; k < 4; ++k) {
            uint32_t idx = base + k;
            if (idx < scene.num_boxes) {
                minx[k] = scene.boxes[idx].bmin.x;
                miny[k] = scene.boxes[idx].bmin.y;
                minz[k] = scene.boxes[idx].bmin.z;
                maxx[k] = scene.boxes[idx].bmax.x;
                maxy[k] = scene.boxes[idx].bmax.y;
                maxz[k] = scene.boxes[idx].bmax.z;
            } else {
                minx[k] = miny[k] = minz[k] = 1e9f;
                maxx[k] = maxy[k] = maxz[k] = 1e9f;
            }
        }
        float t_out[4];
        uint32_t mask = intersect_4boxes_relaxed(
            ray, best.t,
            wasm_v128_load(minx), wasm_v128_load(miny), wasm_v128_load(minz),
            wasm_v128_load(maxx), wasm_v128_load(maxy), wasm_v128_load(maxz),
            t_out
        );
        while (mask) {
            uint32_t k = (uint32_t)__builtin_ctz(mask);
            mask &= mask - 1;
            uint32_t idx = base + k;
            if (idx < scene.num_boxes && t_out[k] < best.t) {
                best.hit = true;
                best.t = t_out[k];
                best.pos = ray.orig + ray.dir * best.t;
                best.mat_id = scene.boxes[idx].mat_id;
                best.is_keyhole_panel = (idx >= 5 && idx <= 8);
                compute_box_normal(scene.boxes[idx], best.pos, &best.normal);
            }
        }
    }

    // Test spheres
    for (uint32_t i = 0; i < scene.num_spheres; ++i) {
        const SpherePrim& sp = scene.spheres[i];
        Vec3 oc = ray.orig - sp.center;
        float b = oc.dot(ray.dir);
        float c = oc.dot(oc) - sp.radius * sp.radius;
        float disc = b * b - c;
        if (disc > 0.0f) {
            float sd = sqrtf(disc);
            float t = -b - sd;
            if (t <= 1e-4f) t = -b + sd;
            if (t > 1e-4f && t < best.t) {
                best.hit = true;
                best.t = t;
                best.pos = ray.orig + ray.dir * t;
                best.normal = (best.pos - sp.center).normalized();
                best.mat_id = sp.mat_id;
                best.is_keyhole_panel = false;
            }
        }
    }

    return best;
}

bool occluded(const Scene& scene, const Vec3& p, const Vec3& dir, float dist) {
    Ray r = Ray::make(p + dir * 1e-3f, dir);
    HitInfo h = intersect_scene(scene, r, dist - 2e-3f);
    return h.hit;
}

Vec3 sample_light_point(const Scene& scene, float u1, float u2, Vec3* out_normal, float* out_area) {
    // Front face of the hidden area light (facing +Z toward the keyhole slit)
    float x = scene.light_min.x + u1 * (scene.light_max.x - scene.light_min.x);
    float y = scene.light_min.y + u2 * (scene.light_max.y - scene.light_min.y);
    float z = scene.light_max.z;
    *out_normal = Vec3(0.0f, 0.0f, 1.0f);
    *out_area = (scene.light_max.x - scene.light_min.x) * (scene.light_max.y - scene.light_min.y);
    return Vec3(x, y, z);
}

} // namespace mlt
