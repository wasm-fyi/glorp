#include "gdsii.hpp"
#include <string.h>

// Simple GdsStreamWriter for generating an authentic big-endian GDSII byte stream
struct GdsWriter {
    uint8_t *buf;
    size_t pos;
    size_t cap;

    void put_u8(uint8_t v) {
        if (pos < cap) buf[pos++] = v;
    }
    void put_u16(uint16_t v) {
        put_u8((uint8_t)(v >> 8));
        put_u8((uint8_t)(v & 0xFF));
    }
    void put_i16(int16_t v) { put_u16((uint16_t)v); }
    void put_i32(int32_t v) {
        uint32_t u = (uint32_t)v;
        put_u8((uint8_t)(u >> 24));
        put_u8((uint8_t)((u >> 16) & 0xFF));
        put_u8((uint8_t)((u >> 8) & 0xFF));
        put_u8((uint8_t)(u & 0xFF));
    }
    void put_rec_header(uint16_t payload_bytes, uint16_t rec) {
        put_u16((uint16_t)(payload_bytes + 4));
        put_u16(rec);
    }
    void put_str(uint16_t rec, const char *s) {
        size_t len = strlen(s);
        size_t padded = (len & 1u) ? (len + 1u) : len;
        put_rec_header((uint16_t)padded, rec);
        for (size_t i = 0; i < padded; i++) {
            put_u8(i < len ? (uint8_t)s[i] : 0);
        }
    }
    // Encode positive double as GDSII 8-byte Excess-64 base-16 float
    void put_real8(double val) {
        if (val == 0.0) {
            for (int i = 0; i < 8; i++) put_u8(0);
            return;
        }
        uint8_t sign = 0;
        if (val < 0.0) { sign = 0x80; val = -val; }
        int exp16 = 64;
        while (val >= 1.0 && exp16 < 127) { val /= 16.0; exp16++; }
        while (val < 1.0 / 16.0 && exp16 > 0) { val *= 16.0; exp16--; }
        uint64_t mant = (uint64_t)(val * (double)(1ULL << 56));
        put_u8((uint8_t)(sign | (uint8_t)exp16));
        for (int shift = 48; shift >= 0; shift -= 8) {
            put_u8((uint8_t)((mant >> shift) & 0xFF));
        }
    }
    void put_boundary(uint8_t layer, int32_t x0, int32_t y0, int32_t x1, int32_t y1) {
        put_rec_header(0, GDS_BOUNDARY);
        put_rec_header(2, GDS_LAYER);    put_i16((int16_t)layer);
        put_rec_header(2, GDS_DATATYPE); put_i16(0);
        put_rec_header(40, GDS_XY);
        put_i32(x0); put_i32(y0);
        put_i32(x1); put_i32(y0);
        put_i32(x1); put_i32(y1);
        put_i32(x0); put_i32(y1);
        put_i32(x0); put_i32(y0);
        put_rec_header(0, GDS_ENDEL);
    }
    void put_path(uint8_t layer, int32_t width, int32_t x0, int32_t y0, int32_t x1, int32_t y1) {
        put_rec_header(0, GDS_PATH);
        put_rec_header(2, GDS_LAYER);    put_i16((int16_t)layer);
        put_rec_header(2, GDS_DATATYPE); put_i16(0);
        put_rec_header(4, GDS_WIDTH);    put_i32(width);
        put_rec_header(16, GDS_XY);
        put_i32(x0); put_i32(y0);
        put_i32(x1); put_i32(y1);
        put_rec_header(0, GDS_ENDEL);
    }
    void put_sref(const char *sname, int32_t x, int32_t y, uint16_t strans, double angle_deg) {
        put_rec_header(0, GDS_SREF);
        put_str(GDS_SNAME, sname);
        if (strans != 0 || angle_deg != 0.0) {
            put_rec_header(2, GDS_STRANS); put_u16(strans);
            if (angle_deg != 0.0) {
                put_rec_header(8, GDS_ANGLE); put_real8(angle_deg);
            }
        }
        put_rec_header(8, GDS_XY);
        put_i32(x); put_i32(y);
        put_rec_header(0, GDS_ENDEL);
    }
    void put_aref(const char *sname, int16_t cols, int16_t rows,
                  int32_t x0, int32_t y0, int32_t dx_col, int32_t dy_row) {
        put_rec_header(0, GDS_AREF);
        put_str(GDS_SNAME, sname);
        put_rec_header(4, GDS_COLROW); put_i16(cols); put_i16(rows);
        put_rec_header(24, GDS_XY);
        put_i32(x0); put_i32(y0);
        put_i32(x0 + dx_col * cols); put_i32(y0);
        put_i32(x0); put_i32(y0 + dy_row * rows);
        put_rec_header(0, GDS_ENDEL);
    }
};

size_t build_synthetic_gdsii_stream(uint8_t *buf, size_t max_bytes) {
    GdsWriter w = { buf, 0, max_bytes };
    w.put_rec_header(2, GDS_HEADER); w.put_i16(600);
    w.put_rec_header(24, GDS_BGNLIB);
    for (int i = 0; i < 12; i++) w.put_i16(2026);
    w.put_str(GDS_LIBNAME, "GLORP_STDCELL");
    w.put_rec_header(16, GDS_UNITS);
    w.put_real8(0.001);
    w.put_real8(1e-9);

    // Cell 0: INV_X1 (CMOS Inverter with DIFF, POLY gate, M1 rails, VIA1, M2 pin)
    w.put_rec_header(24, GDS_BGNSTR);
    for (int i = 0; i < 12; i++) w.put_i16(1);
    w.put_str(GDS_STRNAME, "INV_X1");
    w.put_boundary(LAYER_DIFF, 20, 20, 140, 70);
    w.put_boundary(LAYER_DIFF, 20, 110, 140, 160);
    w.put_boundary(LAYER_POLY, 65, 10, 95, 170);
    w.put_boundary(LAYER_M1, 0, 0, 160, 24);     // VSS rail
    w.put_boundary(LAYER_M1, 0, 156, 160, 180);  // VDD rail
    w.put_boundary(LAYER_M1, 112, 32, 138, 148); // output M1 strap
    w.put_boundary(LAYER_VIA1, 118, 82, 132, 96);
    w.put_boundary(LAYER_M2, 110, 74, 140, 104);
    w.put_rec_header(0, GDS_ENDSTR);

    // Cell 1: NAND2_X1 (Two poly gates, wide M1 interconnect, intentional thin DRC notch)
    w.put_rec_header(24, GDS_BGNSTR);
    for (int i = 0; i < 12; i++) w.put_i16(1);
    w.put_str(GDS_STRNAME, "NAND2_X1");
    w.put_boundary(LAYER_DIFF, 20, 20, 220, 70);
    w.put_boundary(LAYER_DIFF, 20, 110, 220, 160);
    w.put_boundary(LAYER_POLY, 58, 10, 86, 170);
    w.put_boundary(LAYER_POLY, 134, 10, 162, 170);
    w.put_boundary(LAYER_M1, 0, 0, 240, 24);
    w.put_boundary(LAYER_M1, 0, 156, 240, 180);
    w.put_path(LAYER_M1, 22, 100, 45, 205, 45);
    w.put_path(LAYER_M1, 22, 194, 45, 194, 140);
    w.put_boundary(LAYER_VIA1, 186, 120, 202, 136);
    w.put_boundary(LAYER_M2, 180, 112, 210, 144);
    w.put_rec_header(0, GDS_ENDSTR);

    // Cell 2: ROW_TILE (Instantiates INV_X1 + NAND2_X1 with reflections & rotations)
    w.put_rec_header(24, GDS_BGNSTR);
    for (int i = 0; i < 12; i++) w.put_i16(1);
    w.put_str(GDS_STRNAME, "ROW_TILE");
    w.put_sref("INV_X1", 0, 0, 0, 0.0);
    w.put_sref("NAND2_X1", 180, 0, 0, 0.0);
    w.put_sref("INV_X1", 440, 180, 0x8000, 180.0); // mirrored/flipped instance
    w.put_sref("NAND2_X1", 620, 0, 0, 90.0);       // 90 deg rotated
    w.put_path(LAYER_M2, 24, 125, 90, 560, 90);
    w.put_rec_header(0, GDS_ENDSTR);

    // Cell 3: TOP_CHIP (AREF array of ROW_TILE + global bus + intentional DRC test probe)
    w.put_rec_header(24, GDS_BGNSTR);
    for (int i = 0; i < 12; i++) w.put_i16(1);
    w.put_str(GDS_STRNAME, "TOP_CHIP");
    w.put_aref("ROW_TILE", 2, 3, 120, 120, 860, 320);
    w.put_path(LAYER_M2, 30, 80, 60, 1800, 60);
    w.put_path(LAYER_M2, 30, 80, 1160, 1800, 1160);
    // Intentional DRC violation cluster (narrow poly width=8, tight M1 spacing=8, unenclosed via)
    w.put_boundary(LAYER_POLY, 1720, 800, 1728, 860);
    w.put_boundary(LAYER_M1, 1740, 800, 1770, 850);
    w.put_boundary(LAYER_M1, 1778, 800, 1808, 850);
    w.put_boundary(LAYER_VIA1, 1742, 810, 1758, 826);
    w.put_rec_header(0, GDS_ENDSTR);

    w.put_rec_header(0, GDS_ENDLIB);
    return w.pos;
}

static inline uint16_t rd_u16(const uint8_t *p) {
    return (uint16_t)(((uint16_t)p[0] << 8) | p[1]);
}
static inline int16_t rd_i16(const uint8_t *p) { return (int16_t)rd_u16(p); }
static inline int32_t rd_i32(const uint8_t *p) {
    return (int32_t)(((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
                     ((uint32_t)p[2] << 8) | p[3]);
}

static double rd_real8(const uint8_t *p) {
    uint8_t b0 = p[0];
    int neg = (b0 & 0x80) != 0;
    int exp16 = (int)(b0 & 0x7F) - 64;
    uint64_t mant = 0;
    for (int i = 1; i < 8; i++) mant = (mant << 8) | p[i];
    if (mant == 0) return 0.0;
    double v = (double)mant / (double)(1ULL << 56);
    while (exp16 > 0) { v *= 16.0; exp16--; }
    while (exp16 < 0) { v /= 16.0; exp16++; }
    return neg ? -v : v;
}

static int32_t find_or_add_cell(GdsLibrary *lib, const char *name) {
    for (int32_t i = 0; i < lib->n_cells; i++) {
        if (strcmp(lib->cells[i].name, name) == 0) return i;
    }
    if (lib->n_cells >= lib->cap_cells) {
        int32_t ncap = lib->cap_cells ? lib->cap_cells * 2 : 8;
        lib->cells = (GdsCell *)glorp_realloc(lib->cells, (size_t)ncap * sizeof(GdsCell));
        lib->cap_cells = ncap;
    }
    int32_t id = lib->n_cells++;
    memset(&lib->cells[id], 0, sizeof(GdsCell));
    size_t l = strlen(name);
    if (l > 15) l = 15;
    memcpy(lib->cells[id].name, name, l);
    lib->cells[id].name[l] = '\0';
    return id;
}

static void add_elem_to_cell(GdsCell *c, const GdsElem &e) {
    if (c->n_elems >= c->cap_elems) {
        int32_t ncap = c->cap_elems ? c->cap_elems * 2 : 16;
        c->elems = (GdsElem *)glorp_realloc(c->elems, (size_t)ncap * sizeof(GdsElem));
        c->cap_elems = ncap;
    }
    c->elems[c->n_elems++] = e;
}

bool parse_gdsii_stream(const uint8_t *buf, size_t len, GdsLibrary *lib) {
    memset(lib, 0, sizeof(GdsLibrary));
    size_t pos = 0;
    int32_t cur_cell = -1;
    bool in_elem = false;
    GdsElem elem;
    memset(&elem, 0, sizeof(elem));

    while (pos + 4 <= len) {
        uint16_t rec_len = rd_u16(buf + pos);
        uint16_t rec_type = rd_u16(buf + pos + 2);
        if (rec_len < 4 || pos + rec_len > len) return false;
        const uint8_t *pay = buf + pos + 4;
        size_t pay_len = rec_len - 4;

        switch (rec_type) {
            case GDS_UNITS:
                if (pay_len >= 16) lib->dbu_meters = rd_real8(pay + 8);
                break;
            case GDS_STRNAME: {
                char tmp[16];
                size_t cp = pay_len < 15 ? pay_len : 15;
                memcpy(tmp, pay, cp);
                tmp[cp] = '\0';
                cur_cell = find_or_add_cell(lib, tmp);
                break;
            }
            case GDS_BOUNDARY:
            case GDS_PATH:
            case GDS_SREF:
            case GDS_AREF:
                in_elem = true;
                memset(&elem, 0, sizeof(elem));
                elem.kind = (rec_type == GDS_BOUNDARY) ? 0
                          : (rec_type == GDS_PATH) ? 1
                          : (rec_type == GDS_SREF) ? 2 : 3;
                elem.ref_cell = -1;
                elem.cols = 1;
                elem.rows = 1;
                break;
            case GDS_LAYER:
                if (in_elem && pay_len >= 2) elem.layer = (uint8_t)rd_i16(pay);
                break;
            case GDS_WIDTH:
                if (in_elem && pay_len >= 4) elem.width = rd_i32(pay);
                break;
            case GDS_STRANS:
                if (in_elem && pay_len >= 2) elem.strans = rd_u16(pay);
                break;
            case GDS_ANGLE:
                if (in_elem && pay_len >= 8) elem.angle_deg = (int32_t)(rd_real8(pay) + 0.5);
                break;
            case GDS_COLROW:
                if (in_elem && pay_len >= 4) {
                    elem.cols = rd_i16(pay);
                    elem.rows = rd_i16(pay + 2);
                }
                break;
            case GDS_SNAME:
                if (in_elem) {
                    char tmp[16];
                    size_t cp = pay_len < 15 ? pay_len : 15;
                    memcpy(tmp, pay, cp);
                    tmp[cp] = '\0';
                    elem.ref_cell = find_or_add_cell(lib, tmp);
                }
                break;
            case GDS_XY:
                if (in_elem) {
                    int32_t pairs = (int32_t)(pay_len / 8);
                    if (pairs > 8) pairs = 8;
                    elem.n_pts = pairs;
                    for (int32_t i = 0; i < pairs; i++) {
                        elem.pts[2 * i] = rd_i32(pay + i * 8);
                        elem.pts[2 * i + 1] = rd_i32(pay + i * 8 + 4);
                    }
                }
                break;
            case GDS_ENDEL:
                if (in_elem && cur_cell >= 0) {
                    add_elem_to_cell(&lib->cells[cur_cell], elem);
                }
                in_elem = false;
                break;
            case GDS_ENDSTR:
                cur_cell = -1;
                break;
            case GDS_ENDLIB:
                return true;
            default:
                break;
        }
        pos += rec_len;
    }
    return true;
}

static inline void apply_xf_pt(const Transform2D &xf, int32_t x, int32_t y,
                               int32_t *ox, int32_t *oy) {
    if (xf.reflect_x) y = -y;
    int32_t rx = x, ry = y;
    switch (xf.rot_quad & 3) {
        case 1: rx = -y; ry = x; break;
        case 2: rx = -x; ry = -y; break;
        case 3: rx = y; ry = -x; break;
        default: break;
    }
    *ox = rx + xf.tx;
    *oy = ry + xf.ty;
}

static inline Transform2D compose_xf(const Transform2D &parent, const Transform2D &child) {
    int32_t ntx, nty;
    apply_xf_pt(parent, child.tx, child.ty, &ntx, &nty);
    int8_t rot = (int8_t)((parent.rot_quad + (parent.reflect_x ? -child.rot_quad : child.rot_quad)) & 3);
    bool refl = parent.reflect_x ^ child.reflect_x;
    return { ntx, nty, rot, refl };
}

static void push_flat_rect(FlatList *out, IRect r, uint8_t layer, uint16_t tag) {
    if (r.x0 > r.x1) { int32_t t = r.x0; r.x0 = r.x1; r.x1 = t; }
    if (r.y0 > r.y1) { int32_t t = r.y0; r.y0 = r.y1; r.y1 = t; }
    if (r.x0 == r.x1 || r.y0 == r.y1) return;
    if (out->count >= out->cap) {
        int32_t ncap = out->cap ? out->cap * 2 : 128;
        out->items = (FlatRect *)glorp_realloc(out->items, (size_t)ncap * sizeof(FlatRect));
        out->cap = ncap;
    }
    out->items[out->count++] = { r, layer, tag };
}

// Tail-call recursive sibling-walker for GDSII hierarchy flattening
static void flatten_elem_tail(const GdsLibrary *lib, int32_t cell_idx,
                              int32_t elem_idx, Transform2D xf, FlatList *out) {
    if (cell_idx < 0 || cell_idx >= lib->n_cells) return;
    const GdsCell *cell = &lib->cells[cell_idx];
    if (elem_idx >= cell->n_elems) return;

    const GdsElem &e = cell->elems[elem_idx];
    if (e.kind == 0 && e.n_pts >= 4) {
        int32_t minx = 0x7FFFFFFF, miny = 0x7FFFFFFF;
        int32_t maxx = -0x7FFFFFFF, maxy = -0x7FFFFFFF;
        for (int32_t i = 0; i < e.n_pts; i++) {
            int32_t wx, wy;
            apply_xf_pt(xf, e.pts[2 * i], e.pts[2 * i + 1], &wx, &wy);
            if (wx < minx) minx = wx;
            if (wy < miny) miny = wy;
            if (wx > maxx) maxx = wx;
            if (wy > maxy) maxy = wy;
        }
        push_flat_rect(out, { minx, miny, maxx, maxy }, e.layer, (uint16_t)cell_idx);
    } else if (e.kind == 1 && e.n_pts >= 2) {
        int32_t hw = e.width / 2;
        for (int32_t i = 0; i + 1 < e.n_pts; i++) {
            int32_t x0 = e.pts[2 * i], y0 = e.pts[2 * i + 1];
            int32_t x1 = e.pts[2 * i + 2], y1 = e.pts[2 * i + 3];
            int32_t lx0 = (x0 < x1 ? x0 : x1) - hw;
            int32_t ly0 = (y0 < y1 ? y0 : y1) - hw;
            int32_t lx1 = (x0 > x1 ? x0 : x1) + hw;
            int32_t ly1 = (y0 > y1 ? y0 : y1) + hw;
            int32_t wx0, wy0, wx1, wy1;
            apply_xf_pt(xf, lx0, ly0, &wx0, &wy0);
            apply_xf_pt(xf, lx1, ly1, &wx1, &wy1);
            push_flat_rect(out, { wx0, wy0, wx1, wy1 }, e.layer, (uint16_t)cell_idx);
        }
    } else if (e.kind == 2 && e.ref_cell >= 0 && e.n_pts >= 1) {
        int8_t rq = (int8_t)((e.angle_deg / 90) & 3);
        Transform2D local = { e.pts[0], e.pts[1], rq, (e.strans & 0x8000u) != 0 };
        flatten_elem_tail(lib, e.ref_cell, 0, compose_xf(xf, local), out);
    } else if (e.kind == 3 && e.ref_cell >= 0 && e.n_pts >= 3) {
        int32_t dx = (e.cols > 0) ? (e.pts[2] - e.pts[0]) / e.cols : 0;
        int32_t dy = (e.rows > 0) ? (e.pts[5] - e.pts[1]) / e.rows : 0;
        for (int16_t r = 0; r < e.rows; r++) {
            for (int16_t c = 0; c < e.cols; c++) {
                Transform2D local = { e.pts[0] + c * dx, e.pts[1] + r * dy, 0, false };
                flatten_elem_tail(lib, e.ref_cell, 0, compose_xf(xf, local), out);
            }
        }
    }

    if (elem_idx + 1 < cell->n_elems) {
        [[clang::musttail]] return flatten_elem_tail(lib, cell_idx, elem_idx + 1, xf, out);
    }
}

void flatten_gdsii_library(const GdsLibrary *lib, int32_t top_cell_idx, FlatList *out) {
    memset(out, 0, sizeof(FlatList));
    Transform2D id = { 0, 0, 0, false };
    flatten_elem_tail(lib, top_cell_idx, 0, id, out);
}
