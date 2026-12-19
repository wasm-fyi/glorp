#include "obj_mtl.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

namespace {

struct DynBuf {
    char *data;
    size_t len;
    size_t cap;

    void init(size_t initial_cap) {
        cap = initial_cap;
        len = 0;
        data = static_cast<char *>(glorp_malloc(cap));
    }

    void ensure(size_t extra) {
        if (len + extra + 1 <= cap) return;
        size_t ncap = cap * 2;
        while (ncap < len + extra + 1) ncap *= 2;
        data = static_cast<char *>(glorp_realloc(data, ncap));
        cap = ncap;
    }

    void append_str(const char *s) {
        size_t slen = strlen(s);
        ensure(slen);
        memcpy(data + len, s, slen);
        len += slen;
        data[len] = '\0';
    }

    void append_fmt(const char *fmt, ...) {
        char tmp[256];
        va_list ap;
        va_start(ap, fmt);
        int n = vsnprintf(tmp, sizeof(tmp), fmt, ap);
        va_end(ap);
        if (n > 0) {
            size_t copy_n = static_cast<size_t>(n) < sizeof(tmp) ? static_cast<size_t>(n) : sizeof(tmp) - 1;
            ensure(copy_n);
            memcpy(data + len, tmp, copy_n);
            len += copy_n;
            data[len] = '\0';
        }
    }
};

inline bool is_ws(char c) {
    return c == ' ' || c == '\t' || c == '\r';
}

const char *skip_ws(const char *p, const char *end) {
    while (p < end && is_ws(*p)) p++;
    return p;
}

const char *read_token(const char *p, const char *end, char *out, size_t out_cap) {
    p = skip_ws(p, end);
    size_t n = 0;
    while (p < end && !is_ws(*p) && *p != '\n') {
        if (n + 1 < out_cap) out[n++] = *p;
        p++;
    }
    out[n] = '\0';
    return p;
}

float fast_parse_float(const char **pp, const char *end) {
    const char *p = skip_ws(*pp, end);
    char buf[48];
    size_t n = 0;
    while (p < end && !is_ws(*p) && *p != '\n') {
        if (n + 1 < sizeof(buf)) buf[n++] = *p;
        p++;
    }
    buf[n] = '\0';
    *pp = p;
    return static_cast<float>(strtod(buf, nullptr));
}

int fast_parse_int(const char **pp) {
    const char *p = *pp;
    int sign = 1;
    if (*p == '-') {
        sign = -1;
        p++;
    } else if (*p == '+') {
        p++;
    }
    int v = 0;
    while (*p >= '0' && *p <= '9') {
        v = v * 10 + (*p - '0');
        p++;
    }
    *pp = p;
    return sign * v;
}

int resolve_obj_index(int raw_idx, uint32_t count) {
    if (raw_idx > 0) return raw_idx - 1;
    if (raw_idx < 0) return static_cast<int>(count) + raw_idx;
    return -1;
}

} // namespace

void synthesize_obj_mtl_corpus(char **out_obj, size_t *out_obj_len, char **out_mtl, size_t *out_mtl_len) {
    DynBuf mtl{};
    mtl.init(2048);
    mtl.append_str("# Wavefront MTL Material Library\n");
    mtl.append_str("newmtl polished_bronze\nKa 0.21 0.13 0.05\nKd 0.71 0.43 0.18\nKs 0.39 0.27 0.17\nNs 64.0\nNi 1.45\nd 1.0\nillum 2\nmap_Kd bronze_albedo.png\nmap_Bump bronze_nrm.png\n\n");
    mtl.append_str("newmtl carved_marble\nKa 0.18 0.18 0.19\nKd 0.86 0.84 0.80\nKs 0.25 0.25 0.27\nNs 32.0\nNi 1.52\nd 1.0\nillum 2\nmap_Kd marble_vein.png\nmap_Bump marble_bump.png\n\n");
    mtl.append_str("newmtl obsidian_trim\nKa 0.04 0.04 0.05\nKd 0.12 0.13 0.16\nKs 0.88 0.90 0.95\nNs 128.0\nNi 1.65\nd 1.0\nillum 2\nmap_Kd obsidian.png\n\n");
    mtl.append_str("newmtl glazed_ceramic\nKa 0.10 0.16 0.18\nKd 0.24 0.56 0.64\nKs 0.62 0.66 0.68\nNs 96.0\nNi 1.48\nd 0.95\nillum 2\nmap_Kd ceramic_glaze.png\nmap_Bump ceramic_nrm.png\n");

    DynBuf obj{};
    obj.init(65536);
    obj.append_str("# Procedural multi-part Wavefront OBJ asset\nmtllib asset_materials.mtl\n");

    // Part 1: Fluted Lathe Urn (20 rings x 24 sectors, quads -> tests vertex sharing & UV seams)
    obj.append_str("o Fluted_Urn\ng urn_body\nusemtl glazed_ceramic\n");
    constexpr int RINGS = 18;
    constexpr int SECS = 24;
    constexpr float TWO_PI = 6.2831853071795864769f;
    int v_cursor = 1;
    int vt_cursor = 1;
    int vn_cursor = 1;

    for (int r = 0; r <= RINGS; r++) {
        float t = static_cast<float>(r) / static_cast<float>(RINGS);
        float y = (t - 0.5f) * 2.2f;
        float prof = 0.42f + 0.34f * sinf(t * 3.14159265f * 1.15f) - 0.14f * sinf(t * 6.2831853f);
        float dprof = 0.34f * 3.14159265f * 1.15f * cosf(t * 3.14159265f * 1.15f) - 0.14f * 6.2831853f * cosf(t * 6.2831853f);
        for (int s = 0; s <= SECS; s++) {
            float u = static_cast<float>(s) / static_cast<float>(SECS);
            float phi = u * TWO_PI;
            float flute = 1.0f + 0.045f * cosf(phi * 12.0f) * sinf(t * 3.14159265f);
            float rad = prof * flute;
            float cp = cosf(phi);
            float sp = sinf(phi);
            float px = rad * cp;
            float pz = rad * sp;
            float nx = cp;
            float ny = -dprof / 2.2f;
            float nz = sp;
            float nl = sqrtf(nx * nx + ny * ny + nz * nz);
            obj.append_fmt("v %.5f %.5f %.5f\n", px, y, pz);
            obj.append_fmt("vt %.5f %.5f\n", u * 2.0f, t * 2.0f);
            obj.append_fmt("vn %.5f %.5f %.5f\n", nx / nl, ny / nl, nz / nl);
        }
    }

    for (int r = 0; r < RINGS; r++) {
        if (r == 2) obj.append_str("usemtl polished_bronze\n");
        if (r == 4) obj.append_str("usemtl glazed_ceramic\n");
        if (r == 14) obj.append_str("usemtl polished_bronze\n");
        for (int s = 0; s < SECS; s++) {
            int i0 = v_cursor + r * (SECS + 1) + s;
            int i1 = i0 + 1;
            int i2 = i0 + (SECS + 1);
            int i3 = i2 + 1;
            int t0 = vt_cursor + r * (SECS + 1) + s;
            int t1 = t0 + 1;
            int t2 = t0 + (SECS + 1);
            int t3 = t2 + 1;
            int n0 = vn_cursor + r * (SECS + 1) + s;
            int n1 = n0 + 1;
            int n2 = n0 + (SECS + 1);
            int n3 = n2 + 1;
            obj.append_fmt("f %d/%d/%d %d/%d/%d %d/%d/%d %d/%d/%d\n", i0, t0, n0, i1, t1, n1, i3, t3, n3, i2, t2, n2);
        }
    }
    v_cursor += (RINGS + 1) * (SECS + 1);
    vt_cursor += (RINGS + 1) * (SECS + 1);
    vn_cursor += (RINGS + 1) * (SECS + 1);

    // Part 2: Pentagonal/Octagonal Marble Pedestal Base (exercises n-gon fan triangulation & negative indices!)
    obj.append_str("o Marble_Pedestal\ng pedestal_plinth\nusemtl carved_marble\n");
    constexpr int SIDES = 8;
    for (int ring = 0; ring < 2; ring++) {
        float y = ring == 0 ? -1.45f : -1.12f;
        float rad = ring == 0 ? 1.15f : 0.92f;
        for (int s = 0; s < SIDES; s++) {
            float phi = static_cast<float>(s) / static_cast<float>(SIDES) * TWO_PI;
            obj.append_fmt("v %.5f %.5f %.5f\n", rad * cosf(phi), y, rad * sinf(phi));
            obj.append_fmt("vt %.5f %.5f\n", 0.5f + 0.5f * cosf(phi), 0.5f + 0.5f * sinf(phi));
            obj.append_fmt("vn %.5f %.5f %.5f\n", cosf(phi) * 0.7f, ring == 0 ? -0.7f : 0.7f, sinf(phi) * 0.7f);
        }
    }
    // Use negative relative indices for top 8-gon cap!
    obj.append_str("f -8/-8/-8 -7/-7/-7 -6/-6/-6 -5/-5/-5 -4/-4/-4 -3/-3/-3 -2/-2/-2 -1/-1/-1\n");
    for (int s = 0; s < SIDES; s++) {
        int s1 = (s + 1) % SIDES;
        int a0 = v_cursor + s, a1 = v_cursor + s1;
        int b0 = v_cursor + SIDES + s, b1 = v_cursor + SIDES + s1;
        int ta0 = vt_cursor + s, ta1 = vt_cursor + s1;
        int tb0 = vt_cursor + SIDES + s, tb1 = vt_cursor + SIDES + s1;
        int na0 = vn_cursor + s, na1 = vn_cursor + s1;
        int nb0 = vn_cursor + SIDES + s, nb1 = vn_cursor + SIDES + s1;
        obj.append_fmt("f %d/%d/%d %d/%d/%d %d/%d/%d\n", a0, ta0, na0, a1, ta1, na1, b1, tb1, nb1);
        obj.append_fmt("f %d/%d/%d %d/%d/%d %d/%d/%d\n", a0, ta0, na0, b1, tb1, nb1, b0, tb0, nb0);
    }
    v_cursor += SIDES * 2;
    vt_cursor += SIDES * 2;
    vn_cursor += SIDES * 2;

    // Part 3: Obsidian Collar Ring (torus band with triangle faces)
    obj.append_str("o Obsidian_Collar\ng collar_ring\nusemtl obsidian_trim\n");
    constexpr int T_MAJ = 24;
    constexpr int T_MIN = 10;
    for (int i = 0; i <= T_MAJ; i++) {
        float u = static_cast<float>(i) / static_cast<float>(T_MAJ) * TWO_PI;
        float cu = cosf(u), su = sinf(u);
        for (int j = 0; j <= T_MIN; j++) {
            float v = static_cast<float>(j) / static_cast<float>(T_MIN) * TWO_PI;
            float cv = cosf(v), sv = sinf(v);
            float R = 0.62f, r = 0.08f;
            obj.append_fmt("v %.5f %.5f %.5f\n", (R + r * cv) * cu, 0.92f + r * sv, (R + r * cv) * su);
            obj.append_fmt("vt %.5f %.5f\n", static_cast<float>(i) / T_MAJ, static_cast<float>(j) / T_MIN);
            obj.append_fmt("vn %.5f %.5f %.5f\n", cv * cu, sv, cv * su);
        }
    }
    for (int i = 0; i < T_MAJ; i++) {
        for (int j = 0; j < T_MIN; j++) {
            int p0 = i * (T_MIN + 1) + j;
            int p1 = p0 + 1;
            int p2 = p0 + (T_MIN + 1);
            int p3 = p2 + 1;
            obj.append_fmt("f %d/%d/%d %d/%d/%d %d/%d/%d\n",
                v_cursor + p0, vt_cursor + p0, vn_cursor + p0,
                v_cursor + p1, vt_cursor + p1, vn_cursor + p1,
                v_cursor + p3, vt_cursor + p3, vn_cursor + p3);
            obj.append_fmt("f %d/%d/%d %d/%d/%d %d/%d/%d\n",
                v_cursor + p0, vt_cursor + p0, vn_cursor + p0,
                v_cursor + p3, vt_cursor + p3, vn_cursor + p3,
                v_cursor + p2, vt_cursor + p2, vn_cursor + p2);
        }
    }

    *out_obj = obj.data;
    *out_obj_len = obj.len;
    *out_mtl = mtl.data;
    *out_mtl_len = mtl.len;
}

bool parse_mtl_buffer(const char *buf, size_t len, ParsedObjScene *scene) {
    uint32_t cap = 16;
    scene->materials = static_cast<MtlMaterial *>(glorp_calloc(cap, sizeof(MtlMaterial)));
    scene->material_count = 0;

    MtlMaterial *cur = nullptr;
    const char *p = buf;
    const char *end = buf + len;
    char tok[64];

    while (p < end) {
        p = skip_ws(p, end);
        if (p >= end) break;
        if (*p == '\n') { p++; continue; }
        if (*p == '#') {
            while (p < end && *p != '\n') p++;
            continue;
        }
        p = read_token(p, end, tok, sizeof(tok));
        if (strcmp(tok, "newmtl") == 0) {
            if (scene->material_count >= cap) {
                cap *= 2;
                scene->materials = static_cast<MtlMaterial *>(glorp_realloc(scene->materials, cap * sizeof(MtlMaterial)));
            }
            cur = &scene->materials[scene->material_count++];
            memset(cur, 0, sizeof(MtlMaterial));
            cur->d = 1.0f;
            cur->ni = 1.0f;
            p = read_token(p, end, cur->name, sizeof(cur->name));
        } else if (cur != nullptr) {
            if (strcmp(tok, "Ka") == 0) {
                cur->ka[0] = fast_parse_float(&p, end);
                cur->ka[1] = fast_parse_float(&p, end);
                cur->ka[2] = fast_parse_float(&p, end);
            } else if (strcmp(tok, "Kd") == 0) {
                cur->kd[0] = fast_parse_float(&p, end);
                cur->kd[1] = fast_parse_float(&p, end);
                cur->kd[2] = fast_parse_float(&p, end);
            } else if (strcmp(tok, "Ks") == 0) {
                cur->ks[0] = fast_parse_float(&p, end);
                cur->ks[1] = fast_parse_float(&p, end);
                cur->ks[2] = fast_parse_float(&p, end);
            } else if (strcmp(tok, "Ns") == 0) {
                cur->ns = fast_parse_float(&p, end);
            } else if (strcmp(tok, "Ni") == 0) {
                cur->ni = fast_parse_float(&p, end);
            } else if (strcmp(tok, "d") == 0) {
                cur->d = fast_parse_float(&p, end);
            } else if (strcmp(tok, "illum") == 0) {
                p = skip_ws(p, end);
                cur->illum = static_cast<uint32_t>(fast_parse_int(&p));
            } else if (strcmp(tok, "map_Kd") == 0) {
                char tex[64];
                p = read_token(p, end, tex, sizeof(tex));
                cur->map_kd_hash = glorp_fnv1a64_bytes(glorp_fnv1a64_init(), tex, strlen(tex));
            } else if (strcmp(tok, "map_Bump") == 0) {
                char tex[64];
                p = read_token(p, end, tex, sizeof(tex));
                cur->map_bump_hash = glorp_fnv1a64_bytes(glorp_fnv1a64_init(), tex, strlen(tex));
            }
        }
        while (p < end && *p != '\n') p++;
    }
    return scene->material_count > 0;
}

bool parse_obj_buffer(const char *buf, size_t len, ParsedObjScene *scene) {
    uint32_t pos_cap = 2048, uv_cap = 2048, norm_cap = 2048;
    uint32_t pos_cnt = 0, uv_cnt = 0, norm_cnt = 0;
    Vec3 *pos_arr = static_cast<Vec3 *>(glorp_malloc(pos_cap * sizeof(Vec3)));
    Vec2 *uv_arr = static_cast<Vec2 *>(glorp_malloc(uv_cap * sizeof(Vec2)));
    Vec3 *norm_arr = static_cast<Vec3 *>(glorp_malloc(norm_cap * sizeof(Vec3)));

    uint32_t out_cap = 8192;
    scene->unindexed_verts = static_cast<ObjVertex *>(glorp_malloc(out_cap * sizeof(ObjVertex)));
    scene->unindexed_count = 0;

    uint32_t span_cap = 32;
    scene->spans = static_cast<MaterialSpan *>(glorp_malloc(span_cap * sizeof(MaterialSpan)));
    scene->span_count = 0;

    uint32_t cur_mat = 0;
    uint32_t cur_span_start = 0;

    auto flush_span = [&](uint32_t next_mat) {
        if (scene->unindexed_count > cur_span_start) {
            if (scene->span_count >= span_cap) {
                span_cap *= 2;
                scene->spans = static_cast<MaterialSpan *>(glorp_realloc(scene->spans, span_cap * sizeof(MaterialSpan)));
            }
            scene->spans[scene->span_count++] = {cur_mat, cur_span_start, scene->unindexed_count - cur_span_start};
            cur_span_start = scene->unindexed_count;
        }
        cur_mat = next_mat;
    };

    const char *p = buf;
    const char *end = buf + len;
    char tok[64];

    while (p < end) {
        p = skip_ws(p, end);
        if (p >= end) break;
        if (*p == '\n') { p++; continue; }
        if (*p == '#') {
            while (p < end && *p != '\n') p++;
            continue;
        }
        p = read_token(p, end, tok, sizeof(tok));
        if (strcmp(tok, "v") == 0) {
            if (pos_cnt >= pos_cap) {
                pos_cap *= 2;
                pos_arr = static_cast<Vec3 *>(glorp_realloc(pos_arr, pos_cap * sizeof(Vec3)));
            }
            pos_arr[pos_cnt++] = {fast_parse_float(&p, end), fast_parse_float(&p, end), fast_parse_float(&p, end)};
        } else if (strcmp(tok, "vt") == 0) {
            if (uv_cnt >= uv_cap) {
                uv_cap *= 2;
                uv_arr = static_cast<Vec2 *>(glorp_realloc(uv_arr, uv_cap * sizeof(Vec2)));
            }
            uv_arr[uv_cnt++] = {fast_parse_float(&p, end), fast_parse_float(&p, end)};
        } else if (strcmp(tok, "vn") == 0) {
            if (norm_cnt >= norm_cap) {
                norm_cap *= 2;
                norm_arr = static_cast<Vec3 *>(glorp_realloc(norm_arr, norm_cap * sizeof(Vec3)));
            }
            norm_arr[norm_cnt++] = {fast_parse_float(&p, end), fast_parse_float(&p, end), fast_parse_float(&p, end)};
        } else if (strcmp(tok, "usemtl") == 0) {
            char mname[32];
            p = read_token(p, end, mname, sizeof(mname));
            uint32_t found = 0;
            for (uint32_t m = 0; m < scene->material_count; m++) {
                if (strcmp(scene->materials[m].name, mname) == 0) {
                    found = m;
                    break;
                }
            }
            if (found != cur_mat) flush_span(found);
        } else if (strcmp(tok, "f") == 0) {
            ObjVertex poly[16];
            uint32_t poly_n = 0;
            while (p < end && *p != '\n' && poly_n < 16) {
                p = skip_ws(p, end);
                if (p >= end || *p == '\n') break;
                char ftok[64];
                p = read_token(p, end, ftok, sizeof(ftok));
                if (ftok[0] == '\0') break;

                const char *fp = ftok;
                int vi = fast_parse_int(&fp);
                int ti = 0, ni = 0;
                if (*fp == '/') {
                    fp++;
                    if (*fp != '/' && *fp != '\0') ti = fast_parse_int(&fp);
                    if (*fp == '/') {
                        fp++;
                        if (*fp != '\0') ni = fast_parse_int(&fp);
                    }
                }
                int rv = resolve_obj_index(vi, pos_cnt);
                int rt = resolve_obj_index(ti, uv_cnt);
                int rn = resolve_obj_index(ni, norm_cnt);

                ObjVertex v{};
                if (rv >= 0 && static_cast<uint32_t>(rv) < pos_cnt) v.pos = pos_arr[rv];
                if (rt >= 0 && static_cast<uint32_t>(rt) < uv_cnt) v.uv = uv_arr[rt];
                if (rn >= 0 && static_cast<uint32_t>(rn) < norm_cnt) v.norm = norm_arr[rn];
                else v.norm = {0.0f, 1.0f, 0.0f};
                poly[poly_n++] = v;
            }
            // Fan-triangulate polygon
            for (uint32_t i = 1; i + 1 < poly_n; i++) {
                if (scene->unindexed_count + 3 > out_cap) {
                    out_cap *= 2;
                    scene->unindexed_verts = static_cast<ObjVertex *>(glorp_realloc(scene->unindexed_verts, out_cap * sizeof(ObjVertex)));
                }
                scene->unindexed_verts[scene->unindexed_count++] = poly[0];
                scene->unindexed_verts[scene->unindexed_count++] = poly[i];
                scene->unindexed_verts[scene->unindexed_count++] = poly[i + 1];
            }
        }
        while (p < end && *p != '\n') p++;
    }

    flush_span(cur_mat);
    glorp_free(pos_arr);
    glorp_free(uv_arr);
    glorp_free(norm_arr);
    return scene->unindexed_count > 0;
}
