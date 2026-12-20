#include "wkb.h"
#include "glorp_shim.h"
#include <wasm_simd128.h>

static inline void put_u32_order(uint8_t *p, uint32_t v, WkbByteOrder order) {
    if (order == WKB_NDR) {
        p[0] = (uint8_t)(v);
        p[1] = (uint8_t)(v >> 8);
        p[2] = (uint8_t)(v >> 16);
        p[3] = (uint8_t)(v >> 24);
    } else {
        p[0] = (uint8_t)(v >> 24);
        p[1] = (uint8_t)(v >> 16);
        p[2] = (uint8_t)(v >> 8);
        p[3] = (uint8_t)(v);
    }
}

static inline uint32_t get_u32_order(const uint8_t *p, WkbByteOrder order) {
    if (order == WKB_NDR) {
        return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
    }
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

static inline void put_f64_order(uint8_t *p, double d, WkbByteOrder order) {
    uint64_t u;
    __builtin_memcpy(&u, &d, 8);
    if (order == WKB_NDR) {
        for (int i = 0; i < 8; i++) p[i] = (uint8_t)(u >> (i * 8));
    } else {
        for (int i = 0; i < 8; i++) p[i] = (uint8_t)(u >> ((7 - i) * 8));
    }
}

static inline double get_f64_order(const uint8_t *p, WkbByteOrder order) {
    uint64_t u = 0;
    if (order == WKB_NDR) {
        for (int i = 7; i >= 0; i--) u = (u << 8) | (uint64_t)p[i];
    } else {
        for (int i = 0; i < 8; i++) u = (u << 8) | (uint64_t)p[i];
    }
    double d;
    __builtin_memcpy(&d, &u, 8);
    return d;
}

static int w_u8(WkbWriter *w, uint8_t b) {
    if (w->pos + 1 > w->cap) return 0;
    w->buf[w->pos++] = b;
    return 1;
}

static int w_u32(WkbWriter *w, uint32_t v) {
    if (w->pos + 4 > w->cap) return 0;
    put_u32_order(w->buf + w->pos, v, w->order);
    w->pos += 4;
    return 1;
}

static int w_coord(WkbWriter *w, const WkbCoord *c, uint8_t has_z, uint8_t has_m) {
    size_t need = 16u + (has_z ? 8u : 0u) + (has_m ? 8u : 0u);
    if (w->pos + need > w->cap) return 0;
    put_f64_order(w->buf + w->pos, c->x, w->order); w->pos += 8;
    put_f64_order(w->buf + w->pos, c->y, w->order); w->pos += 8;
    if (has_z) { put_f64_order(w->buf + w->pos, c->z, w->order); w->pos += 8; }
    if (has_m) { put_f64_order(w->buf + w->pos, c->m, w->order); w->pos += 8; }
    return 1;
}

void wkb_writer_init(WkbWriter *w, uint8_t *buf, size_t cap, WkbByteOrder order) {
    w->buf = buf;
    w->cap = cap;
    w->pos = 0;
    w->order = order;
}

int wkb_write_geom(WkbWriter *w, const WkbGeom *g) {
    if (!w_u8(w, (uint8_t)w->order)) return 0;
    uint32_t type_code = (uint32_t)g->base_type;
    if (g->has_z && g->has_m) type_code += WKB_DIM_ZM;
    else if (g->has_z) type_code += WKB_DIM_Z;
    else if (g->has_m) type_code += WKB_DIM_M;
    if (!w_u32(w, type_code)) return 0;

    switch (g->base_type) {
    case WKB_POINT:
        return w_coord(w, &g->u.point, g->has_z, g->has_m);
    case WKB_LINESTRING:
        if (!w_u32(w, g->u.line.count)) return 0;
        for (uint32_t i = 0; i < g->u.line.count; i++) {
            if (!w_coord(w, &g->u.line.pts[i], g->has_z, g->has_m)) return 0;
        }
        return 1;
    case WKB_POLYGON:
        if (!w_u32(w, g->u.poly.num_rings)) return 0;
        for (uint32_t r = 0; r < g->u.poly.num_rings; r++) {
            const WkbRing *ring = &g->u.poly.rings[r];
            if (!w_u32(w, ring->count)) return 0;
            for (uint32_t i = 0; i < ring->count; i++) {
                if (!w_coord(w, &ring->pts[i], g->has_z, g->has_m)) return 0;
            }
        }
        return 1;
    case WKB_MULTIPOINT:
    case WKB_MULTILINESTRING:
    case WKB_MULTIPOLYGON:
    case WKB_GEOMETRYCOLLECTION:
        if (!w_u32(w, g->u.collection.count)) return 0;
        for (uint32_t i = 0; i < g->u.collection.count; i++) {
            if (!wkb_write_geom(w, &g->u.collection.items[i])) return 0;
        }
        return 1;
    }
    return 0;
}

static int r_u8(WkbReader *r, uint8_t *out) {
    if (r->pos + 1 > r->len) return 0;
    *out = r->buf[r->pos++];
    return 1;
}

static int r_u32(WkbReader *r, WkbByteOrder order, uint32_t *out) {
    if (r->pos + 4 > r->len) return 0;
    *out = get_u32_order(r->buf + r->pos, order);
    r->pos += 4;
    return 1;
}

static int r_coord(WkbReader *r, WkbByteOrder order, uint8_t has_z, uint8_t has_m, WkbCoord *out) {
    size_t need = 16u + (has_z ? 8u : 0u) + (has_m ? 8u : 0u);
    if (r->pos + need > r->len) return 0;
    out->x = get_f64_order(r->buf + r->pos, order); r->pos += 8;
    out->y = get_f64_order(r->buf + r->pos, order); r->pos += 8;
    out->z = has_z ? get_f64_order(r->buf + r->pos, order) : 0.0;
    if (has_z) r->pos += 8;
    out->m = has_m ? get_f64_order(r->buf + r->pos, order) : 0.0;
    if (has_m) r->pos += 8;
    return 1;
}

static int r_ring(WkbReader *r, WkbByteOrder order, uint8_t has_z, uint8_t has_m, WkbRing *out) {
    uint32_t n = 0;
    if (!r_u32(r, order, &n) || n > 65536u) return 0;
    out->count = n;
    out->pts = n ? (WkbCoord *)glorp_malloc((size_t)n * sizeof(WkbCoord)) : NULL;
    if (n && !out->pts) return 0;
    for (uint32_t i = 0; i < n; i++) {
        if (!r_coord(r, order, has_z, has_m, &out->pts[i])) return 0;
    }
    return 1;
}

int wkb_read_geom(WkbReader *r, WkbGeom *out) {
    uint8_t ord_b = 0;
    if (!r_u8(r, &ord_b) || (ord_b != WKB_XDR && ord_b != WKB_NDR)) return 0;
    WkbByteOrder order = (WkbByteOrder)ord_b;

    uint32_t tcode = 0;
    if (!r_u32(r, order, &tcode)) return 0;
    out->raw_type = tcode;

    /* Handle both ISO SQL/MM (+1000/+2000/+3000) and EWKB Z/M high-bit flags */
    uint8_t has_z = 0, has_m = 0;
    uint32_t base = tcode;
    if ((tcode & 0x80000000u) || (tcode & 0x40000000u)) {
        has_z = (tcode & 0x80000000u) != 0;
        has_m = (tcode & 0x40000000u) != 0;
        base = tcode & 0x0FFFFFFFu;
    } else {
        uint32_t dim = (tcode / 1000u) * 1000u;
        base = tcode % 1000u;
        has_z = (dim == WKB_DIM_Z || dim == WKB_DIM_ZM);
        has_m = (dim == WKB_DIM_M || dim == WKB_DIM_ZM);
    }
    if (base < WKB_POINT || base > WKB_GEOMETRYCOLLECTION) return 0;
    out->base_type = (WkbBaseType)base;
    out->has_z = has_z;
    out->has_m = has_m;

    switch (out->base_type) {
    case WKB_POINT:
        return r_coord(r, order, has_z, has_m, &out->u.point);
    case WKB_LINESTRING:
        return r_ring(r, order, has_z, has_m, &out->u.line);
    case WKB_POLYGON: {
        uint32_t nr = 0;
        if (!r_u32(r, order, &nr) || nr > 1024u) return 0;
        out->u.poly.num_rings = nr;
        out->u.poly.rings = nr ? (WkbRing *)glorp_malloc((size_t)nr * sizeof(WkbRing)) : NULL;
        if (nr && !out->u.poly.rings) return 0;
        for (uint32_t i = 0; i < nr; i++) {
            if (!r_ring(r, order, has_z, has_m, &out->u.poly.rings[i])) return 0;
        }
        return 1;
    }
    case WKB_MULTIPOINT:
    case WKB_MULTILINESTRING:
    case WKB_MULTIPOLYGON:
    case WKB_GEOMETRYCOLLECTION: {
        uint32_t nc = 0;
        if (!r_u32(r, order, &nc) || nc > 1024u) return 0;
        out->u.collection.count = nc;
        out->u.collection.items = nc ? (WkbGeom *)glorp_malloc((size_t)nc * sizeof(WkbGeom)) : NULL;
        if (nc && !out->u.collection.items) return 0;
        for (uint32_t i = 0; i < nc; i++) {
            if (!wkb_read_geom(r, &out->u.collection.items[i])) return 0;
        }
        return 1;
    }
    }
    return 0;
}

void wkb_bbox_init(WkbBBox *bb) {
    bb->min_x = 1e300; bb->min_y = 1e300; bb->min_z = 1e300;
    bb->max_x = -1e300; bb->max_y = -1e300; bb->max_z = -1e300;
    bb->vertex_count = 0;
    bb->has_z = 0;
}

static void bbox_coords_simd(WkbBBox *bb, const WkbCoord *pts, uint32_t n, uint8_t has_z) {
    if (n == 0) return;
    v128_t vmin_xy = wasm_f64x2_make(bb->min_x, bb->min_y);
    v128_t vmax_xy = wasm_f64x2_make(bb->max_x, bb->max_y);
    v128_t vmin_z  = wasm_f64x2_splat(bb->min_z);
    v128_t vmax_z  = wasm_f64x2_splat(bb->max_z);

    uint32_t i = 0;
    for (; i + 2 <= n; i += 2) {
        v128_t xy0 = wasm_v128_load(&pts[i].x);
        v128_t xy1 = wasm_v128_load(&pts[i + 1].x);
        vmin_xy = wasm_f64x2_min(vmin_xy, wasm_f64x2_min(xy0, xy1));
        vmax_xy = wasm_f64x2_max(vmax_xy, wasm_f64x2_max(xy0, xy1));
        if (has_z) {
            v128_t zv = wasm_f64x2_make(pts[i].z, pts[i + 1].z);
            vmin_z = wasm_f64x2_min(vmin_z, zv);
            vmax_z = wasm_f64x2_max(vmax_z, zv);
        }
    }
    if (i < n) {
        v128_t xy = wasm_v128_load(&pts[i].x);
        vmin_xy = wasm_f64x2_min(vmin_xy, xy);
        vmax_xy = wasm_f64x2_max(vmax_xy, xy);
        if (has_z) {
            v128_t zv = wasm_f64x2_splat(pts[i].z);
            vmin_z = wasm_f64x2_min(vmin_z, zv);
            vmax_z = wasm_f64x2_max(vmax_z, zv);
        }
    }

    bb->min_x = wasm_f64x2_extract_lane(vmin_xy, 0);
    bb->min_y = wasm_f64x2_extract_lane(vmin_xy, 1);
    bb->max_x = wasm_f64x2_extract_lane(vmax_xy, 0);
    bb->max_y = wasm_f64x2_extract_lane(vmax_xy, 1);
    if (has_z) {
        bb->has_z = 1;
        double z0 = wasm_f64x2_extract_lane(vmin_z, 0);
        double z1 = wasm_f64x2_extract_lane(vmin_z, 1);
        bb->min_z = z0 < z1 ? z0 : z1;
        double Z0 = wasm_f64x2_extract_lane(vmax_z, 0);
        double Z1 = wasm_f64x2_extract_lane(vmax_z, 1);
        bb->max_z = Z0 > Z1 ? Z0 : Z1;
    }
    bb->vertex_count += n;
}

void wkb_bbox_from_ndr_coords_simd(WkbBBox *bb, const uint8_t *ndr_xy_bytes, uint32_t n_pts) {
    v128_t vmin = wasm_f64x2_make(bb->min_x, bb->min_y);
    v128_t vmax = wasm_f64x2_make(bb->max_x, bb->max_y);
    for (uint32_t i = 0; i < n_pts; i++) {
        v128_t xy = wasm_v128_load(ndr_xy_bytes + (size_t)i * 16u);
        vmin = wasm_f64x2_min(vmin, xy);
        vmax = wasm_f64x2_max(vmax, xy);
    }
    bb->min_x = wasm_f64x2_extract_lane(vmin, 0);
    bb->min_y = wasm_f64x2_extract_lane(vmin, 1);
    bb->max_x = wasm_f64x2_extract_lane(vmax, 0);
    bb->max_y = wasm_f64x2_extract_lane(vmax, 1);
    bb->vertex_count += n_pts;
}

void wkb_bbox_accumulate_simd(WkbBBox *bb, const WkbGeom *g) {
    switch (g->base_type) {
    case WKB_POINT:
        bbox_coords_simd(bb, &g->u.point, 1, g->has_z);
        break;
    case WKB_LINESTRING:
        bbox_coords_simd(bb, g->u.line.pts, g->u.line.count, g->has_z);
        break;
    case WKB_POLYGON:
        for (uint32_t r = 0; r < g->u.poly.num_rings; r++) {
            bbox_coords_simd(bb, g->u.poly.rings[r].pts, g->u.poly.rings[r].count, g->has_z);
        }
        break;
    case WKB_MULTIPOINT:
    case WKB_MULTILINESTRING:
    case WKB_MULTIPOLYGON:
    case WKB_GEOMETRYCOLLECTION:
        for (uint32_t i = 0; i < g->u.collection.count; i++) {
            wkb_bbox_accumulate_simd(bb, &g->u.collection.items[i]);
        }
        break;
    }
}

double wkb_ring_signed_area(const WkbRing *ring) {
    if (ring->count < 3) return 0.0;
    double sum = 0.0;
    for (uint32_t i = 0; i + 1 < ring->count; i++) {
        sum += ring->pts[i].x * ring->pts[i + 1].y - ring->pts[i + 1].x * ring->pts[i].y;
    }
    return 0.5 * sum;
}

double wkb_geom_area(const WkbGeom *g) {
    if (g->base_type == WKB_POLYGON) {
        if (g->u.poly.num_rings == 0) return 0.0;
        double a = wkb_ring_signed_area(&g->u.poly.rings[0]);
        if (a < 0.0) a = -a;
        for (uint32_t r = 1; r < g->u.poly.num_rings; r++) {
            double h = wkb_ring_signed_area(&g->u.poly.rings[r]);
            if (h < 0.0) h = -h;
            a -= h;
        }
        return a > 0.0 ? a : 0.0;
    }
    if (g->base_type == WKB_MULTIPOLYGON || g->base_type == WKB_GEOMETRYCOLLECTION) {
        double total = 0.0;
        for (uint32_t i = 0; i < g->u.collection.count; i++) {
            total += wkb_geom_area(&g->u.collection.items[i]);
        }
        return total;
    }
    return 0.0;
}

static int ring_contains(const WkbRing *ring, double px, double py) {
    int inside = 0;
    for (uint32_t i = 0, j = ring->count - 1; i < ring->count; j = i++) {
        double xi = ring->pts[i].x, yi = ring->pts[i].y;
        double xj = ring->pts[j].x, yj = ring->pts[j].y;
        int intersect = ((yi > py) != (yj > py)) &&
                        (px < (xj - xi) * (py - yi) / (yj - yi) + xi);
        if (intersect) inside = !inside;
    }
    return inside;
}

int wkb_point_in_polygon(const WkbPolygon *poly, double px, double py) {
    if (poly->num_rings == 0) return 0;
    if (!ring_contains(&poly->rings[0], px, py)) return 0;
    for (uint32_t r = 1; r < poly->num_rings; r++) {
        if (ring_contains(&poly->rings[r], px, py)) return 0;
    }
    return 1;
}

static inline uint32_t part1by1(uint32_t n) {
    n &= 0x0000FFFFu;
    n = (n ^ (n << 8)) & 0x00FF00FFu;
    n = (n ^ (n << 4)) & 0x0F0F0F0Fu;
    n = (n ^ (n << 2)) & 0x33333333u;
    n = (n ^ (n << 1)) & 0x55555555u;
    return n;
}

uint32_t wkb_quantize_morton_grid(const WkbBBox *bb, double px, double py) {
    double dx = bb->max_x - bb->min_x;
    double dy = bb->max_y - bb->min_y;
    if (dx <= 1e-12) dx = 1.0;
    if (dy <= 1e-12) dy = 1.0;
    double nx = ((px - bb->min_x) / dx) * 65535.0;
    double ny = ((py - bb->min_y) / dy) * 65535.0;
    if (nx < 0.0) nx = 0.0;
    if (ny < 0.0) ny = 0.0;
    if (nx > 65535.0) nx = 65535.0;
    if (ny > 65535.0) ny = 65535.0;

    v128_t vec = wasm_f64x2_make(nx, ny);
    v128_t iv  = wasm_i32x4_trunc_sat_f64x2_zero(vec);
    uint32_t qx = (uint32_t)wasm_i32x4_extract_lane(iv, 0);
    uint32_t qy = (uint32_t)wasm_i32x4_extract_lane(iv, 1);
    return (part1by1(qy) << 1) | part1by1(qx);
}
