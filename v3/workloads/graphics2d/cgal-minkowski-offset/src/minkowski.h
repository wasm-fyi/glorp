#ifndef MINKOWSKI_H
#define MINKOWSKI_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

typedef struct {
    double x;
    double y;
} Vec2;

typedef struct {
    Vec2 *pts;
    size_t count;
    bool is_hole;
} PolyRing;

typedef struct {
    PolyRing *rings;
    size_t num_rings;
} Polygon2D;

typedef struct {
    Vec2 a;
    Vec2 b;
} ConvSeg;

typedef struct {
    uint32_t raw_conv_segs;
    uint32_t split_segs;
    uint32_t faces_total;
    uint32_t faces_kept;
    uint32_t exn_guards;
    double total_area;
    double total_perim;
    uint64_t geom_hash;
} MinkowskiStats;

Polygon2D build_cad_part(uint32_t part_id);
Polygon2D build_tool_footprint(uint32_t tool_id, double radius);

size_t extract_convolution_cycles(const Polygon2D *p, const Polygon2D *q,
                                  ConvSeg *out_segs, size_t max_segs,
                                  uint32_t *out_exn_guards);

MinkowskiStats solve_minkowski_arrangement(const ConvSeg *segs, size_t num_segs,
                                           uint32_t exn_guards_in, uint32_t seed);

/* Imported from src/minkowski_exn.wat via wasm-merge */
int32_t minkowski_guard_segment_exn(double len2, double det, int32_t seg_id);

#endif
