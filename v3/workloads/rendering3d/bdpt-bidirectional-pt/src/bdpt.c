#include "bdpt.h"

/* Converts solid-angle PDF at `curr` toward `next` into area-measure PDF at `next` */
static inline float convert_density(float pdf_solid_angle, const Vertex *curr, const Vertex *next) {
    Vec3 d = v3_sub(next->pos, curr->pos);
    float inv_dist2 = 1.0f / (v3_len2(d) + 1.0e-12f);
    float pdf = pdf_solid_angle * inv_dist2;
    if (next->type != VTX_CAMERA) {
        Vec3 dir = v3_scale(d, __builtin_sqrtf(inv_dist2));
        pdf *= absf(v3_dot(next->ng, dir));
    }
    return pdf;
}

static inline float light_select_pmf(const Scene *scene, int light_id) {
    if (light_id < 0 || light_id >= scene->num_lights) return 0.0f;
    const AreaLight *L = &scene->lights[light_id];
    return (L->area * v3_luminance(L->emission)) / (scene->total_light_power + 1.0e-12f);
}

static int sample_light_index(const Scene *scene, float u, float *pmf_out) {
    float target = u * scene->total_light_power;
    float acc = 0.0f;
    for (int i = 0; i < scene->num_lights; i++) {
        float p = scene->lights[i].area * v3_luminance(scene->lights[i].emission);
        acc += p;
        if (target <= acc || i == scene->num_lights - 1) {
            *pmf_out = p / (scene->total_light_power + 1.0e-12f);
            return i;
        }
    }
    *pmf_out = 1.0f;
    return 0;
}

static inline Vec3 sample_area_light_point(const AreaLight *L, float u1, float u2) {
    Vec3 e1 = v3_sub(L->p1, L->p0);
    Vec3 e2 = v3_sub(L->p3, L->p0);
    Vec3 p = v3_smadd(e1, u1, L->p0);
    return v3_smadd(e2, u2, p);
}

/* Computes pinhole camera solid-angle PDF and sensor importance We for a ray direction */
static inline float camera_pdf_we(const Camera *cam, Vec3 dir, float *we_out, float *px_out, float *py_out) {
    float cos_theta = v3_dot(dir, cam->forward);
    if (cos_theta <= 1.0e-5f) return 0.0f;
    float t_plane = cam->img_plane_dist / cos_theta;
    Vec3 p_plane = v3_scale(dir, t_plane);
    float ndc_x = v3_dot(p_plane, cam->right) / cam->aspect;
    float ndc_y = v3_dot(p_plane, cam->up);
    if (ndc_x < -1.0f || ndc_x >= 1.0f || ndc_y < -1.0f || ndc_y >= 1.0f) {
        return 0.0f;
    }
    if (px_out) *px_out = (ndc_x * 0.5f + 0.5f) * (float)cam->width;
    if (py_out) *py_out = (0.5f - ndc_y * 0.5f) * (float)cam->height;
    /* Image plane area A = (2 * aspect) * 2 = 4 * aspect */
    float img_area = 4.0f * cam->aspect;
    float cos3 = cos_theta * cos_theta * cos_theta;
    float pdf_dir = (cam->img_plane_dist * cam->img_plane_dist) / (img_area * cos3);
    if (we_out) {
        *we_out = pdf_dir / cos_theta;
    }
    return pdf_dir;
}

static inline float vertex_pdf_light_origin(const Scene *scene, const Vertex *v) {
    if (v->light_id < 0) return 0.0f;
    float pmf = light_select_pmf(scene, v->light_id);
    return pmf / (scene->lights[v->light_id].area + 1.0e-12f);
}

static inline float vertex_pdf_light_dir(const Vertex *v_light, const Vertex *v_next) {
    Vec3 d = v3_sub(v_next->pos, v_light->pos);
    float dist2 = v3_len2(d);
    if (dist2 < 1.0e-12f) return 0.0f;
    Vec3 dir = v3_scale(d, 1.0f / __builtin_sqrtf(dist2));
    float cos_l = v3_dot(v_light->ng, dir);
    if (cos_l <= 0.0f) return 0.0f;
    float pdf_w = cos_l * BDPT_INV_PI; /* Cosine-weighted hemisphere emission */
    float pdf_a = pdf_w / dist2;
    if (v_next->type != VTX_CAMERA) {
        pdf_a *= absf(v3_dot(v_next->ng, dir));
    }
    return pdf_a;
}

static inline float vertex_pdf_to(const Scene *scene, const Vertex *curr, const Vertex *prev, const Vertex *next) {
    if (curr->type == VTX_LIGHT) {
        return vertex_pdf_light_dir(curr, next);
    }
    Vec3 wn = v3_norm(v3_sub(next->pos, curr->pos));
    float pdf_w = 0.0f;
    if (curr->type == VTX_CAMERA) {
        pdf_w = camera_pdf_we(&scene->cam, wn, NULL, NULL, NULL);
    } else {
        Vec3 wp = prev ? v3_norm(v3_sub(prev->pos, curr->pos)) : curr->wo;
        pdf_w = bsdf_pdf(&scene->materials[curr->mat_id], curr->ns, wp, wn);
    }
    return convert_density(pdf_w, curr, next);
}

/* Shared random walk generating surface vertices for both camera and light subpaths */
static int random_walk(
    const Scene *scene,
    const BVH *bvh,
    Ray ray,
    Vec3 beta,
    float pdf_fwd_dir,
    int max_depth,
    TransportMode mode,
    Vertex *path,
    Rng *rng,
    uint64_t *ray_counter
) {
    if (max_depth == 0) return 0;
    int bounces = 0;
    float pdf_fwd = pdf_fwd_dir;
    float pdf_rev = 0.0f;

    while (bounces < max_depth) {
        HitInfo hit;
        (*ray_counter)++;
        if (!bvh_intersect(bvh, scene, ray, &hit)) {
            break;
        }

        Vertex *prev = &path[bounces];
        Vertex *curr = &path[bounces + 1];

        curr->type = VTX_SURFACE;
        curr->pos = hit.pos;
        curr->ng = hit.ng;
        curr->ns = hit.ns;
        curr->wo = v3_neg(ray.dir);
        curr->beta = beta;
        curr->mat_id = hit.mat_id;
        curr->light_id = hit.light_id;
        curr->is_delta = false;
        curr->pdf_fwd = convert_density(pdf_fwd, prev, curr);
        curr->pdf_rev = 0.0f;

        bounces++;
        if (bounces >= max_depth) {
            break;
        }

        const Material *mat = &scene->materials[hit.mat_id];
        if (mat->kind == MAT_EMISSIVE) {
            break;
        }

        /* Sample BSDF for continuation direction */
        float u1 = rng_f32(rng);
        float u2 = rng_f32(rng);
        float u3 = rng_f32(rng);
        BsdfSample bs = bsdf_sample(mat, curr->pos, curr->ns, curr->wo, u1, u2, u3, mode);
        if (!bs.valid || bs.pdf <= 1.0e-7f || v3_is_black(bs.f)) {
            break;
        }

        float cos_i = absf(v3_dot(curr->ns, bs.wi));
        beta = v3_mul(beta, v3_scale(bs.f, cos_i / bs.pdf));
        curr->is_delta = bs.is_delta;

        if (bs.is_delta) {
            pdf_fwd = 0.0f;
            pdf_rev = 0.0f;
        } else {
            pdf_fwd = bs.pdf;
            pdf_rev = bsdf_pdf(mat, curr->ns, bs.wi, curr->wo);
        }

        /* Back-fill previous vertex's reverse area density */
        prev->pdf_rev = convert_density(pdf_rev, curr, prev);

        /* Russian Roulette after depth 2 to bound path length cleanly */
        if (bounces >= 3) {
            float q = clampf(v3_max_comp(beta), 0.05f, 0.92f);
            if (rng_f32(rng) > q) {
                break;
            }
            beta = v3_scale(beta, 1.0f / q);
        }

        Vec3 offset_n = (v3_dot(bs.wi, curr->ng) >= 0.0f) ? curr->ng : v3_neg(curr->ng);
        ray = ray_make(v3_smadd(offset_n, 2.0f * BDPT_EPS, curr->pos), bs.wi, BDPT_EPS, 1.0e20f);
    }

    return bounces;
}

static int generate_camera_subpath(
    const Scene *scene,
    const BVH *bvh,
    float px,
    float py,
    int max_depth,
    Vertex *cam_path,
    Rng *rng,
    uint64_t *ray_counter
) {
    const Camera *cam = &scene->cam;
    float ndc_x = (px / (float)cam->width) * 2.0f - 1.0f;
    float ndc_y = 1.0f - (py / (float)cam->height) * 2.0f;

    Vec3 dir = v3_scale(cam->forward, cam->img_plane_dist);
    dir = v3_smadd(cam->right, ndc_x * cam->aspect, dir);
    dir = v3_smadd(cam->up, ndc_y, dir);
    dir = v3_norm(dir);

    float pdf_dir = camera_pdf_we(cam, dir, NULL, NULL, NULL);
    cam_path[0].type = VTX_CAMERA;
    cam_path[0].pos = cam->eye;
    cam_path[0].ng = cam->forward;
    cam_path[0].ns = cam->forward;
    cam_path[0].wo = dir;
    cam_path[0].beta = v3_splat(1.0f);
    cam_path[0].pdf_fwd = 1.0f;
    cam_path[0].pdf_rev = 0.0f;
    cam_path[0].mat_id = -1;
    cam_path[0].light_id = -1;
    cam_path[0].is_delta = false;

    Ray ray = ray_make(cam->eye, dir, BDPT_EPS, 1.0e20f);
    return 1 + random_walk(scene, bvh, ray, v3_splat(1.0f), pdf_dir, max_depth - 1, TRANSPORT_RADIANCE, cam_path, rng, ray_counter);
}

static int generate_light_subpath(
    const Scene *scene,
    const BVH *bvh,
    int max_depth,
    Vertex *light_path,
    Rng *rng,
    uint64_t *ray_counter
) {
    if (max_depth == 0 || scene->num_lights == 0) return 0;

    float pmf_light = 1.0f;
    int lid = sample_light_index(scene, rng_f32(rng), &pmf_light);
    const AreaLight *L = &scene->lights[lid];

    Vec3 pos = sample_area_light_point(L, rng_f32(rng), rng_f32(rng));
    float pdf_pos = pmf_light / (L->area + 1.0e-12f);

    /* Sample cosine-weighted hemisphere emission direction */
    float u1 = rng_f32(rng);
    float u2 = rng_f32(rng);
    float r = __builtin_sqrtf(clampf(u1, 0.0f, 1.0f));
    float phi = BDPT_TWO_PI * u2;
    float lz = __builtin_sqrtf(clampf(1.0f - u1, 0.0f, 1.0f));
    Vec3 t_ax, b_ax;
    build_onb(L->normal, &t_ax, &b_ax);
    Vec3 dir = local_to_world(v3(r * cosf(phi), r * sinf(phi), lz), t_ax, b_ax, L->normal);
    float pdf_dir = lz * BDPT_INV_PI;

    light_path[0].type = VTX_LIGHT;
    light_path[0].pos = pos;
    light_path[0].ng = L->normal;
    light_path[0].ns = L->normal;
    light_path[0].wo = dir;
    light_path[0].beta = v3_scale(L->emission, 1.0f / (pdf_pos + 1.0e-12f));
    light_path[0].pdf_fwd = pdf_pos;
    light_path[0].pdf_rev = 0.0f;
    light_path[0].mat_id = L->mat_id;
    light_path[0].light_id = lid;
    light_path[0].is_delta = false;

    if (pdf_dir <= 1.0e-7f) return 1;
    Vec3 beta = v3_scale(L->emission, lz / (pdf_pos * pdf_dir + 1.0e-12f));
    Ray ray = ray_make(v3_smadd(L->normal, 2.0f * BDPT_EPS, pos), dir, BDPT_EPS, 1.0e20f);
    return 1 + random_walk(scene, bvh, ray, beta, pdf_dir, max_depth - 1, TRANSPORT_IMPORTANCE, light_path, rng, ray_counter);
}

static inline float remap0(float f) {
    return (f != 0.0f) ? f : 1.0f;
}

/* Exact Veach (1997) Balance-Heuristic Multiple Importance Sampling (MIS) Weight */
static float compute_mis_weight(
    const Scene *scene,
    Vertex *light_path,
    Vertex *cam_path,
    const Vertex *sampled_vtx,
    int s,
    int t
) {
    if (s + t == 2) return 1.0f;

    /* Temporarily patch connection vertices without mutating subpath arenas permanently */
    Vertex *qs = (s > 0) ? &light_path[s - 1] : NULL;
    Vertex *pt = (t > 0) ? &cam_path[t - 1] : NULL;
    Vertex *qs_minus = (s > 1) ? &light_path[s - 2] : NULL;
    Vertex *pt_minus = (t > 1) ? &cam_path[t - 2] : NULL;

    /* Save originals */
    Vertex saved_qs, saved_pt;
    float saved_qs_minus_rev = 0.0f, saved_pt_minus_rev = 0.0f;
    if (qs) saved_qs = *qs;
    if (pt) saved_pt = *pt;
    if (qs_minus) saved_qs_minus_rev = qs_minus->pdf_rev;
    if (pt_minus) saved_pt_minus_rev = pt_minus->pdf_rev;

    if (s == 1 && sampled_vtx) {
        *qs = *sampled_vtx;
    } else if (t == 1 && sampled_vtx) {
        *pt = *sampled_vtx;
    }

    if (pt) pt->is_delta = false;
    if (qs) qs->is_delta = false;

    /* Recompute reverse PDFs across the connection edge */
    if (pt) {
        if (s > 0) {
            pt->pdf_rev = vertex_pdf_to(scene, qs, qs_minus, pt);
        } else {
            /* s == 0: camera hit emitter directly */
            pt->pdf_rev = vertex_pdf_light_origin(scene, pt);
        }
    }
    if (pt_minus) {
        if (s > 0) {
            pt_minus->pdf_rev = vertex_pdf_to(scene, pt, qs, pt_minus);
        } else {
            pt_minus->pdf_rev = vertex_pdf_light_dir(pt, pt_minus);
        }
    }
    if (qs) {
        qs->pdf_rev = vertex_pdf_to(scene, pt, pt_minus, qs);
    }
    if (qs_minus) {
        qs_minus->pdf_rev = vertex_pdf_to(scene, qs, pt, qs_minus);
    }

    float sum_ri = 0.0f;

    /* Walk backward along camera subpath */
    float ri = 1.0f;
    for (int i = t - 1; i > 0; i--) {
        ri *= remap0(cam_path[i].pdf_rev) / remap0(cam_path[i].pdf_fwd);
        if (!cam_path[i].is_delta && !cam_path[i - 1].is_delta) {
            sum_ri += ri;
        }
    }

    /* Walk backward along light subpath */
    ri = 1.0f;
    for (int i = s - 1; i >= 0; i--) {
        ri *= remap0(light_path[i].pdf_rev) / remap0(light_path[i].pdf_fwd);
        bool delta_prev = (i > 0) ? light_path[i - 1].is_delta : false;
        if (!light_path[i].is_delta && !delta_prev) {
            sum_ri += ri;
        }
    }

    /* Restore patched fields */
    if (qs) *qs = saved_qs;
    if (pt) *pt = saved_pt;
    if (qs_minus) qs_minus->pdf_rev = saved_qs_minus_rev;
    if (pt_minus) pt_minus->pdf_rev = saved_pt_minus_rev;

    float w = 1.0f / (1.0f + sum_ri);
    return (w >= 0.0f && w <= 1.0f) ? w : 0.0f;
}

/* Evaluates connection strategy (s, t) and returns MIS-weighted radiance contribution */
static Vec3 connect_bdpt(
    const Scene *scene,
    const BVH *bvh,
    Vertex *light_path,
    Vertex *cam_path,
    int s,
    int t,
    Rng *rng,
    BdptFilm *film,
    float *mis_w_out,
    bool *is_splat_out,
    int *splat_px_out,
    int *splat_py_out
) {
    *mis_w_out = 0.0f;
    *is_splat_out = false;
    Vec3 L = v3_splat(0.0f);
    Vertex sampled;
    bool has_sampled = false;

    if (s == 0) {
        /* Direct camera hit on an emissive luminaire */
        const Vertex *pt = &cam_path[t - 1];
        if (pt->light_id < 0) return L;
        const AreaLight *light = &scene->lights[pt->light_id];
        if (v3_dot(light->normal, pt->wo) <= 0.0f) return L;
        L = v3_mul(pt->beta, light->emission);
    } else if (t == 1) {
        /* Light tracing: connect light vertex qs directly to pinhole camera */
        const Vertex *qs = &light_path[s - 1];
        if (qs->type != VTX_SURFACE || qs->is_delta) return L;
        Vec3 to_cam = v3_sub(scene->cam.eye, qs->pos);
        float dist2 = v3_len2(to_cam);
        if (dist2 < 1.0e-8f) return L;
        float dist = __builtin_sqrtf(dist2);
        Vec3 wi = v3_scale(to_cam, 1.0f / dist);
        Vec3 cam_dir = v3_neg(wi);

        float we = 0.0f, px = 0.0f, py = 0.0f;
        float pdf_dir = camera_pdf_we(&scene->cam, cam_dir, &we, &px, &py);
        if (pdf_dir <= 0.0f) return L;

        Vec3 f = bsdf_eval(&scene->materials[qs->mat_id], qs->pos, qs->ns, qs->wo, wi);
        if (v3_is_black(f)) return L;

        float cos_s = absf(v3_dot(qs->ns, wi));
        float cos_c = v3_dot(scene->cam.forward, cam_dir);
        if (cos_s <= 1.0e-6f || cos_c <= 1.0e-6f) return L;

        film->total_rays++;
        if (bvh_occluded(bvh, scene, qs->pos, scene->cam.eye)) return L;

        float geom = (cos_s * cos_c) / dist2;
        L = v3_scale(v3_mul(qs->beta, f), we * geom);

        sampled.type = VTX_CAMERA;
        sampled.pos = scene->cam.eye;
        sampled.ng = scene->cam.forward;
        sampled.ns = scene->cam.forward;
        sampled.wo = cam_dir;
        sampled.beta = v3_splat(1.0f);
        sampled.pdf_fwd = 1.0f;
        sampled.pdf_rev = 0.0f;
        sampled.mat_id = -1;
        sampled.light_id = -1;
        sampled.is_delta = false;
        has_sampled = true;

        *is_splat_out = true;
        *splat_px_out = (int)px;
        *splat_py_out = (int)py;
    } else if (s == 1) {
        /* Next Event Estimation: sample a fresh light point and connect to cam_path[t-1] */
        const Vertex *pt = &cam_path[t - 1];
        if (pt->type != VTX_SURFACE || pt->is_delta) return L;

        float pmf_light = 1.0f;
        int lid = sample_light_index(scene, rng_f32(rng), &pmf_light);
        const AreaLight *light = &scene->lights[lid];
        Vec3 lpos = sample_area_light_point(light, rng_f32(rng), rng_f32(rng));
        float pdf_area = pmf_light / (light->area + 1.0e-12f);

        Vec3 to_light = v3_sub(lpos, pt->pos);
        float dist2 = v3_len2(to_light);
        if (dist2 < 1.0e-8f) return L;
        float dist = __builtin_sqrtf(dist2);
        Vec3 wi = v3_scale(to_light, 1.0f / dist);

        float cos_l = v3_dot(light->normal, v3_neg(wi));
        float cos_t = v3_dot(pt->ns, wi);
        if (cos_l <= 1.0e-6f || cos_t <= 1.0e-6f) return L;

        Vec3 f = bsdf_eval(&scene->materials[pt->mat_id], pt->pos, pt->ns, pt->wo, wi);
        if (v3_is_black(f)) return L;

        film->total_rays++;
        if (bvh_occluded(bvh, scene, pt->pos, lpos)) return L;

        float geom = (cos_t * cos_l) / dist2;
        L = v3_scale(v3_mul(v3_mul(pt->beta, f), light->emission), geom / (pdf_area + 1.0e-12f));

        sampled.type = VTX_LIGHT;
        sampled.pos = lpos;
        sampled.ng = light->normal;
        sampled.ns = light->normal;
        sampled.wo = v3_neg(wi);
        sampled.beta = v3_scale(light->emission, 1.0f / (pdf_area + 1.0e-12f));
        sampled.pdf_fwd = pdf_area;
        sampled.pdf_rev = 0.0f;
        sampled.mat_id = light->mat_id;
        sampled.light_id = lid;
        sampled.is_delta = false;
        has_sampled = true;
    } else {
        /* General interior connection: light_path[s-1] <-> cam_path[t-1] */
        const Vertex *qs = &light_path[s - 1];
        const Vertex *pt = &cam_path[t - 1];
        if (qs->type != VTX_SURFACE || pt->type != VTX_SURFACE) return L;
        if (qs->is_delta || pt->is_delta) return L;

        Vec3 diff = v3_sub(qs->pos, pt->pos);
        float dist2 = v3_len2(diff);
        if (dist2 < 1.0e-8f) return L;
        float dist = __builtin_sqrtf(dist2);
        Vec3 dir_t_to_s = v3_scale(diff, 1.0f / dist);
        Vec3 dir_s_to_t = v3_neg(dir_t_to_s);

        float cos_t = absf(v3_dot(pt->ns, dir_t_to_s));
        float cos_s = absf(v3_dot(qs->ns, dir_s_to_t));
        if (cos_t <= 1.0e-6f || cos_s <= 1.0e-6f) return L;

        Vec3 ft = bsdf_eval(&scene->materials[pt->mat_id], pt->pos, pt->ns, pt->wo, dir_t_to_s);
        if (v3_is_black(ft)) return L;
        Vec3 fs = bsdf_eval(&scene->materials[qs->mat_id], qs->pos, qs->ns, qs->wo, dir_s_to_t);
        if (v3_is_black(fs)) return L;

        film->total_rays++;
        if (bvh_occluded(bvh, scene, pt->pos, qs->pos)) return L;

        float geom = (cos_t * cos_s) / dist2;
        L = v3_scale(v3_mul(v3_mul(qs->beta, fs), v3_mul(ft, pt->beta)), geom);
    }

    if (v3_is_black(L)) return v3_splat(0.0f);

    float mis_w = compute_mis_weight(scene, light_path, cam_path, has_sampled ? &sampled : NULL, s, t);
    *mis_w_out = mis_w;
    Vec3 weighted = v3_scale(L, mis_w);
    /* Clamp extreme caustic fireflies softly for numerical stability */
    float lum = v3_luminance(weighted);
    if (lum > 40.0f) {
        weighted = v3_scale(weighted, 40.0f / lum);
    }
    return weighted;
}

void bdpt_render(const Scene *scene, const BVH *bvh, BdptFilm *film) {
    const int w = film->width;
    const int h = film->height;
    const int spp = film->spp;
    const int total_px = w * h;

    for (int i = 0; i < total_px; i++) {
        film->direct_pixels[i] = v3_splat(0.0f);
        film->splat_pixels[i] = v3_splat(0.0f);
    }
    for (int s = 0; s <= BDPT_MAX_LIGHT_VERTS; s++) {
        for (int t = 0; t <= BDPT_MAX_CAM_VERTS; t++) {
            film->mis_luma[s][t] = 0.0;
            film->mis_weight_sum[s][t] = 0.0;
            film->mis_count[s][t] = 0;
        }
    }
    film->total_rays = 0;

    Vertex cam_path[BDPT_MAX_CAM_VERTS];
    Vertex light_path[BDPT_MAX_LIGHT_VERTS];

    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            Rng rng;
            rng_init(&rng, 0x626470745f6d6973ULL ^ (uint64_t)(y * w + x) * 0x9e3779b97f4a7c15ULL, (uint64_t)(y * 131 + x + 1));

            Vec3 pixel_sum = v3_splat(0.0f);
            for (int sample = 0; sample < spp; sample++) {
                float jx = (float)x + rng_f32(&rng);
                float jy = (float)y + rng_f32(&rng);

                int n_cam = generate_camera_subpath(scene, bvh, jx, jy, BDPT_MAX_CAM_VERTS, cam_path, &rng, &film->total_rays);
                int n_light = generate_light_subpath(scene, bvh, BDPT_MAX_LIGHT_VERTS, light_path, &rng, &film->total_rays);

                for (int t = 1; t <= n_cam; t++) {
                    for (int s = 0; s <= n_light; s++) {
                        int depth = t + s - 2;
                        if ((s == 1 && t == 1) || depth < 0 || depth > BDPT_MAX_DEPTH) {
                            continue;
                        }
                        float mis_w = 0.0f;
                        bool is_splat = false;
                        int spx = 0, spy = 0;
                        Vec3 contrib = connect_bdpt(
                            scene, bvh, light_path, cam_path, s, t, &rng, film,
                            &mis_w, &is_splat, &spx, &spy
                        );
                        if (!v3_is_black(contrib)) {
                            film->mis_luma[s][t] += (double)v3_luminance(contrib);
                            film->mis_weight_sum[s][t] += (double)mis_w;
                            film->mis_count[s][t]++;

                            if (is_splat) {
                                if (spx >= 0 && spx < w && spy >= 0 && spy < h) {
                                    int sidx = spy * w + spx;
                                    film->splat_pixels[sidx] = v3_add(film->splat_pixels[sidx], contrib);
                                }
                            } else {
                                pixel_sum = v3_add(pixel_sum, contrib);
                            }
                        }
                    }
                }
            }

            film->direct_pixels[y * w + x] = v3_scale(pixel_sum, 1.0f / (float)spp);
        }
    }
}
