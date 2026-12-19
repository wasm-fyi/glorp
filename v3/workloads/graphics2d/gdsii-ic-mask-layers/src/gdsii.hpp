#ifndef GDSII_HPP
#define GDSII_HPP

#include <stddef.h>
#include <stdint.h>

extern "C" {
#include "glorp_shim.h"
}

// GDSII Record Types (high byte = record type, low byte = data type)
enum GdsRec : uint16_t {
    GDS_HEADER   = 0x0002,
    GDS_BGNLIB   = 0x0102,
    GDS_LIBNAME  = 0x0206,
    GDS_UNITS    = 0x0305,
    GDS_ENDLIB   = 0x0400,
    GDS_BGNSTR   = 0x0502,
    GDS_STRNAME  = 0x0606,
    GDS_ENDSTR   = 0x0700,
    GDS_BOUNDARY = 0x0800,
    GDS_PATH     = 0x0900,
    GDS_SREF     = 0x0A00,
    GDS_AREF     = 0x0B00,
    GDS_ENDEL    = 0x1100,
    GDS_SNAME    = 0x1206,
    GDS_COLROW   = 0x1302,
    GDS_XY       = 0x1003,
    GDS_LAYER    = 0x0D02,
    GDS_DATATYPE = 0x0E02,
    GDS_WIDTH    = 0x0F03,
    GDS_STRANS   = 0x1A01,
    GDS_MAG      = 0x1B05,
    GDS_ANGLE    = 0x1C05,
};

enum MaskLayer : uint8_t {
    LAYER_DIFF = 0,
    LAYER_POLY = 1,
    LAYER_M1   = 2,
    LAYER_VIA1 = 3,
    LAYER_M2   = 4,
    LAYER_COUNT = 5,
};

struct IRect {
    int32_t x0, y0, x1, y1;
};

struct Transform2D {
    int32_t tx, ty;
    int8_t rot_quad; // 0, 1 (90), 2 (180), 3 (270)
    bool reflect_x;
};

struct GdsElem {
    uint8_t kind; // 0=BOUNDARY, 1=PATH, 2=SREF, 3=AREF
    uint8_t layer;
    int32_t width;
    int32_t pts[16]; // up to 8 XY pairs
    int32_t n_pts;
    int32_t ref_cell;
    uint16_t strans;
    int16_t cols, rows;
    int32_t angle_deg;
};

struct GdsCell {
    char name[16];
    GdsElem *elems;
    int32_t n_elems;
    int32_t cap_elems;
};

struct GdsLibrary {
    double dbu_meters;
    GdsCell *cells;
    int32_t n_cells;
    int32_t cap_cells;
};

struct FlatRect {
    IRect r;
    uint8_t layer;
    uint16_t cell_tag;
};

struct FlatList {
    FlatRect *items;
    int32_t count;
    int32_t cap;
};

// Ousterhout Corner-Stitching Tile
// Pointers are indices into Plane::tiles (-1 = boundary/null)
struct Tile {
    int32_t x0, y0, x1, y1;
    int32_t tr; // top-right neighbor
    int32_t bl; // bottom-left neighbor
    int32_t rt; // right-top neighbor
    int32_t lb; // left-bottom neighbor
    uint8_t solid; // 0=space, >0=solid mask
};

struct TilePlane {
    Tile *tiles;
    int32_t count;
    int32_t cap;
    int32_t root_hint;
    int32_t bx0, by0, bx1, by1;
};

enum DrcRuleKind : uint8_t {
    DRC_MIN_WIDTH = 1,
    DRC_MIN_SPACE = 2,
    DRC_VIA_ENCLOSURE = 3,
    DRC_DENSITY = 4,
};

struct DrcViolation {
    uint8_t kind;
    uint8_t layer;
    int32_t x0, y0, x1, y1;
    int32_t measured;
    int32_t required;
};

struct DrcReport {
    DrcViolation *items;
    int32_t count;
    int32_t cap;
    uint64_t total_solid_area;
    uint64_t total_perimeter;
};

// GDSII binary synthesis, parsing, and tail-call hierarchy flattening
size_t build_synthetic_gdsii_stream(uint8_t *buf, size_t max_bytes);
bool parse_gdsii_stream(const uint8_t *buf, size_t len, GdsLibrary *lib);
void flatten_gdsii_library(const GdsLibrary *lib, int32_t top_cell_idx, FlatList *out);

// Corner-stitching tile plane & Manhattan Booleans
void plane_init(TilePlane *p, int32_t x0, int32_t y0, int32_t x1, int32_t y1);
int32_t plane_find_point(const TilePlane *p, int32_t x, int32_t y);
void plane_insert_rect(TilePlane *p, IRect r, uint8_t solid_val);
void plane_boolean_op(const TilePlane *pa, const TilePlane *pb,
                      uint8_t op, TilePlane *out); // op: 0=OR, 1=AND, 2=DIFF, 3=XOR
uint64_t plane_hash(const TilePlane *p, uint64_t seed);

// DRC Spacing / Width / Enclosure / Density Audit
void run_drc_checks(const TilePlane planes[LAYER_COUNT], DrcReport *rep);

#endif
