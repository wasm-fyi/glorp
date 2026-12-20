#ifndef WKB_H
#define WKB_H

#include <stdint.h>
#include <stddef.h>

typedef enum {
    WKB_XDR = 0, /* Big-endian */
    WKB_NDR = 1  /* Little-endian */
} WkbByteOrder;

typedef enum {
    WKB_POINT = 1,
    WKB_LINESTRING = 2,
    WKB_POLYGON = 3,
    WKB_MULTIPOINT = 4,
    WKB_MULTILINESTRING = 5,
    WKB_MULTIPOLYGON = 6,
    WKB_GEOMETRYCOLLECTION = 7
} WkbBaseType;

#define WKB_DIM_2D  0u
#define WKB_DIM_Z   1000u
#define WKB_DIM_M   2000u
#define WKB_DIM_ZM  3000u

typedef struct {
    double min_x, min_y, min_z;
    double max_x, max_y, max_z;
    uint32_t vertex_count;
    uint8_t has_z;
} WkbBBox;

typedef struct {
    double x;
    double y;
    double z;
    double m;
} WkbCoord;

typedef struct {
    uint32_t count;
    WkbCoord *pts;
} WkbRing;

typedef struct {
    uint32_t num_rings;
    WkbRing *rings;
} WkbPolygon;

typedef struct WkbGeom {
    uint32_t raw_type;
    WkbBaseType base_type;
    uint8_t has_z;
    uint8_t has_m;
    union {
        WkbCoord point;
        WkbRing line;
        WkbPolygon poly;
        struct {
            uint32_t count;
            struct WkbGeom *items;
        } collection;
    } u;
} WkbGeom;

typedef struct {
    uint8_t *buf;
    size_t cap;
    size_t pos;
    WkbByteOrder order;
} WkbWriter;

typedef struct {
    const uint8_t *buf;
    size_t len;
    size_t pos;
} WkbReader;

void wkb_writer_init(WkbWriter *w, uint8_t *buf, size_t cap, WkbByteOrder order);
int  wkb_write_geom(WkbWriter *w, const WkbGeom *g);
int  wkb_read_geom(WkbReader *r, WkbGeom *out);

void wkb_bbox_init(WkbBBox *bb);
void wkb_bbox_accumulate_simd(WkbBBox *bb, const WkbGeom *g);
void wkb_bbox_from_ndr_coords_simd(WkbBBox *bb, const uint8_t *ndr_xy_bytes, uint32_t n_pts);

double wkb_ring_signed_area(const WkbRing *ring);
double wkb_geom_area(const WkbGeom *g);
int    wkb_point_in_polygon(const WkbPolygon *poly, double px, double py);
uint32_t wkb_quantize_morton_grid(const WkbBBox *bb, double px, double py);

#endif
