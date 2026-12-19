#include "wkb.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>

static uint8_t g_wkb_ndr[65536];
static uint8_t g_wkb_xdr[65536];

static uint64_t splitmix64(uint64_t *state) {
    *state += 0x9e3779b97f4a7c15ULL;
    uint64_t z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    return z ^ (z >> 31);
}

static uint64_t fnv64_mix(uint64_t h, uint64_t v) {
    return (h ^ v) * 1099511628211ULL;
}

static WkbRing make_circle_ring(double cx, double cy, double cz, double radius, uint32_t segs, int cw, uint64_t *rng) {
    WkbRing r;
    r.count = segs + 1;
    r.pts = (WkbCoord *)glorp_malloc((size_t)r.count * sizeof(WkbCoord));
    const double two_pi = 6.28318530717958647692;
    for (uint32_t i = 0; i < segs; i++) {
        double frac = (double)i / (double)segs;
        double ang = (cw ? -two_pi : two_pi) * frac;
        double jitter = 1.0 + 0.08 * ((double)(splitmix64(rng) & 1023u) / 1023.0 - 0.5);
        r.pts[i].x = cx + cos(ang) * radius * jitter;
        r.pts[i].y = cy + sin(ang) * radius * jitter;
        r.pts[i].z = cz + sin(ang * 2.0) * 12.5;
        r.pts[i].m = (double)i;
    }
    r.pts[segs] = r.pts[0];
    return r;
}

static WkbGeom make_polygon_with_hole(double cx, double cy, double cz, double r_outer, uint32_t segs, uint8_t has_z, uint64_t *rng) {
    WkbGeom g = {0};
    g.base_type = WKB_POLYGON;
    g.has_z = has_z;
    g.u.poly.num_rings = 2;
    g.u.poly.rings = (WkbRing *)glorp_malloc(2u * sizeof(WkbRing));
    g.u.poly.rings[0] = make_circle_ring(cx, cy, cz, r_outer, segs, 0, rng);
    g.u.poly.rings[1] = make_circle_ring(cx + r_outer * 0.15, cy, cz + 2.0, r_outer * 0.35, segs / 2, 1, rng);
    return g;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t rng = 0x574B425F47454F01ULL;
    uint64_t h = 14695981039346656037ULL;

    /* 1. Build a 3D MultiPolygon (Z) with 6 polygons (each with exterior + hole ring) */
    WkbGeom mp = {0};
    mp.base_type = WKB_MULTIPOLYGON;
    mp.has_z = 1;
    mp.u.collection.count = 6;
    mp.u.collection.items = (WkbGeom *)glorp_malloc(6u * sizeof(WkbGeom));
    for (uint32_t i = 0; i < 6; i++) {
        double cx = -122.4 + (double)i * 0.35;
        double cy = 37.7 + (double)(i & 1) * 0.28;
        double cz = 40.0 + (double)i * 15.0;
        mp.u.collection.items[i] = make_polygon_with_hole(cx, cy, cz, 0.12 + 0.015 * (double)i, 40, 1, &rng);
    }

    /* 2. Encode to NDR (little-endian) and XDR (big-endian) WKB streams */
    WkbWriter w_ndr, w_xdr;
    wkb_writer_init(&w_ndr, g_wkb_ndr, sizeof(g_wkb_ndr), WKB_NDR);
    wkb_writer_init(&w_xdr, g_wkb_xdr, sizeof(g_wkb_xdr), WKB_XDR);
    if (!wkb_write_geom(&w_ndr, &mp) || !wkb_write_geom(&w_xdr, &mp)) {
        return 0xDEAD0001ULL;
    }
    if (w_ndr.pos != w_xdr.pos) {
        return 0xDEAD0002ULL;
    }
    size_t wkb_len = w_ndr.pos;

    /* Hash raw WKB wire streams with real vendored XXH64 */
    uint64_t xxh_ndr = XXH64(g_wkb_ndr, wkb_len, 0x12345678ULL);
    uint64_t xxh_xdr = XXH64(g_wkb_xdr, wkb_len, 0x12345678ULL);
    h = fnv64_mix(h, xxh_ndr);
    h = fnv64_mix(h, xxh_xdr);

    /* 3. Decode both NDR and XDR back and cross-verify exact structural & geometric match */
    WkbReader r_ndr = { g_wkb_ndr, wkb_len, 0 };
    WkbReader r_xdr = { g_wkb_xdr, wkb_len, 0 };
    WkbGeom dec_ndr = {0}, dec_xdr = {0};
    if (!wkb_read_geom(&r_ndr, &dec_ndr) || !wkb_read_geom(&r_xdr, &dec_xdr)) {
        return 0xDEAD0003ULL;
    }
    if (r_ndr.pos != wkb_len || r_xdr.pos != wkb_len) {
        return 0xDEAD0004ULL;
    }

    WkbBBox bb_ndr, bb_xdr;
    wkb_bbox_init(&bb_ndr);
    wkb_bbox_init(&bb_xdr);
    wkb_bbox_accumulate_simd(&bb_ndr, &dec_ndr);
    wkb_bbox_accumulate_simd(&bb_xdr, &dec_xdr);

    if (bb_ndr.vertex_count != bb_xdr.vertex_count ||
        bb_ndr.min_x != bb_xdr.min_x || bb_ndr.max_x != bb_xdr.max_x ||
        bb_ndr.min_y != bb_xdr.min_y || bb_ndr.max_y != bb_xdr.max_y ||
        bb_ndr.min_z != bb_xdr.min_z || bb_ndr.max_z != bb_xdr.max_z) {
        return 0xDEAD0005ULL;
    }

    double area_ndr = wkb_geom_area(&dec_ndr);
    double area_xdr = wkb_geom_area(&dec_xdr);
    if (fabs(area_ndr - area_xdr) > 1e-12) {
        return 0xDEAD0006ULL;
    }

    /* 4. Point-in-polygon tests (inside outer ring, inside hole, outside) & Morton quantization */
    uint32_t inside_hits = 0;
    for (uint32_t i = 0; i < dec_ndr.u.collection.count; i++) {
        const WkbPolygon *p = &dec_ndr.u.collection.items[i].u.poly;
        double cx = -122.4 + (double)i * 0.35;
        double cy = 37.7 + (double)(i & 1) * 0.28;
        /* Center-left is outside hole & inside outer ring; center-right (+0.15*r) is inside hole */
        if (wkb_point_in_polygon(p, cx - 0.07, cy)) inside_hits++;
        if (wkb_point_in_polygon(p, cx + 0.018, cy)) return 0xDEAD0007ULL; /* inside hole must be 0 */
        h = fnv64_mix(h, wkb_quantize_morton_grid(&bb_ndr, cx, cy));
    }
    h = fnv64_mix(h, inside_hits);

    /* 5. Direct SIMD bbox pass over NDR-encoded 2D LineString raw wire bytes */
    WkbGeom line2d = {0};
    line2d.base_type = WKB_LINESTRING;
    line2d.has_z = 0;
    line2d.u.line = make_circle_ring(-73.98, 40.75, 0.0, 0.45, 256, 0, &rng);
    wkb_writer_init(&w_ndr, g_wkb_ndr, sizeof(g_wkb_ndr), WKB_NDR);
    if (!wkb_write_geom(&w_ndr, &line2d)) return 0xDEAD0008ULL;
    /* Raw NDR LineString header is 1 (order) + 4 (type) + 4 (numPoints) = 9 bytes */
    WkbBBox bb_raw;
    wkb_bbox_init(&bb_raw);
    wkb_bbox_from_ndr_coords_simd(&bb_raw, g_wkb_ndr + 9, line2d.u.line.count);
    h = fnv64_mix(h, wkb_quantize_morton_grid(&bb_raw, -73.98, 40.75));
    h = fnv64_mix(h, XXH64(&bb_ndr, sizeof(bb_ndr), 0x99887766ULL));

    uint64_t area_bits = 0;
    __builtin_memcpy(&area_bits, &area_ndr, 8);
    h = fnv64_mix(h, area_bits);
    return h;
}
