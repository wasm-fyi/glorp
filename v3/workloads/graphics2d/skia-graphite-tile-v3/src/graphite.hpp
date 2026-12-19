#pragma once

#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"

namespace graphite {

constexpr int CANVAS_W = 256;
constexpr int CANVAS_H = 256;
constexpr int TILE_SIZE = 32;
constexpr int TILES_X = CANVAS_W / TILE_SIZE;
constexpr int TILES_Y = CANVAS_H / TILE_SIZE;
constexpr int NUM_TILES = TILES_X * TILES_Y;

constexpr int MASK_ATLAS_W = 1024;
constexpr int MASK_ATLAS_H = 1024;
constexpr int SDF_ATLAS_W = 512;
constexpr int SDF_ATLAS_H = 512;

constexpr int MAX_PATH_VERBS = 128;
constexpr int MAX_PATH_PTS = 256;
constexpr int MAX_FLAT_EDGES = 512;
constexpr int MAX_DRAW_OPS = 128;
constexpr int MAX_ATLAS_ENTRIES = 256;

struct Vec2 {
    float x;
    float y;
};

struct IRect {
    int32_t x0, y0, x1, y1;
    int32_t width() const { return x1 > x0 ? x1 - x0 : 0; }
    int32_t height() const { return y1 > y0 ? y1 - y0 : 0; }
    bool empty() const { return x1 <= x0 || y1 <= y0; }
};

struct Affine2D {
    float m00, m01, tx;
    float m10, m11, ty;

    static Affine2D identity() { return {1.0f, 0.0f, 0.0f, 0.0f, 1.0f, 0.0f}; }
    static Affine2D translate(float x, float y) { return {1.0f, 0.0f, x, 0.0f, 1.0f, y}; }

    Vec2 apply(Vec2 p) const {
        return {m00 * p.x + m01 * p.y + tx, m10 * p.x + m11 * p.y + ty};
    }
};

enum class PathVerb : uint8_t {
    MoveTo = 0,
    LineTo = 1,
    QuadTo = 2,
    CubicTo = 3,
    Close = 4,
};

struct VectorPath {
    PathVerb verbs[MAX_PATH_VERBS];
    Vec2 pts[MAX_PATH_PTS];
    uint16_t verb_count = 0;
    uint16_t pt_count = 0;
    uint8_t even_odd = 0; // 0 = nonzero, 1 = even-odd

    void reset() {
        verb_count = 0;
        pt_count = 0;
        even_odd = 0;
    }

    void move_to(float x, float y) {
        if (verb_count < MAX_PATH_VERBS && pt_count < MAX_PATH_PTS) {
            verbs[verb_count++] = PathVerb::MoveTo;
            pts[pt_count++] = {x, y};
        }
    }

    void line_to(float x, float y) {
        if (verb_count < MAX_PATH_VERBS && pt_count < MAX_PATH_PTS) {
            verbs[verb_count++] = PathVerb::LineTo;
            pts[pt_count++] = {x, y};
        }
    }

    void quad_to(float cx, float cy, float x, float y) {
        if (verb_count < MAX_PATH_VERBS && pt_count + 2 <= MAX_PATH_PTS) {
            verbs[verb_count++] = PathVerb::QuadTo;
            pts[pt_count++] = {cx, cy};
            pts[pt_count++] = {x, y};
        }
    }

    void cubic_to(float c1x, float c1y, float c2x, float c2y, float x, float y) {
        if (verb_count < MAX_PATH_VERBS && pt_count + 3 <= MAX_PATH_PTS) {
            verbs[verb_count++] = PathVerb::CubicTo;
            pts[pt_count++] = {c1x, c1y};
            pts[pt_count++] = {c2x, c2y};
            pts[pt_count++] = {x, y};
        }
    }

    void close() {
        if (verb_count < MAX_PATH_VERBS) {
            verbs[verb_count++] = PathVerb::Close;
        }
    }
};

struct FlatEdge {
    float x0, y0, x1, y1;
};

struct FlatPath {
    FlatEdge edges[MAX_FLAT_EDGES];
    uint16_t count = 0;
    float min_x = 1e9f, min_y = 1e9f, max_x = -1e9f, max_y = -1e9f;
};

enum class PaintKind : uint8_t {
    Solid = 0,
    LinearGrad = 1,
    RadialGrad = 2,
};

enum class BlendMode : uint8_t {
    SrcOver = 0,
    Screen = 1,
    Multiply = 2,
};

enum class DrawKind : uint8_t {
    FillMask = 0,
    SdfStroke = 1,
    SdfDropShadow = 2,
};

struct RGBA {
    uint8_t r, g, b, a;
};

struct PaintStyle {
    PaintKind kind = PaintKind::Solid;
    BlendMode blend = BlendMode::SrcOver;
    RGBA c0 = {255, 255, 255, 255};
    RGBA c1 = {255, 255, 255, 255};
    float p0x = 0.0f, p0y = 0.0f;
    float p1x = 1.0f, p1y = 0.0f;
    float stroke_half_width = 1.5f;
    float sdf_aa_width = 1.25f;
    float dash_period = 0.0f; // 0 = solid stroke
};

enum class AtlasKind : uint8_t {
    MaskR8 = 0,
    SdfQ88 = 1,
};

struct AtlasEntry {
    uint64_t key = 0;
    AtlasKind kind = AtlasKind::MaskR8;
    uint16_t atlas_x = 0;
    uint16_t atlas_y = 0;
    uint16_t width = 0;
    uint16_t height = 0;
    uint8_t occupied = 0;
};

struct DrawOp {
    DrawKind draw_kind;
    PaintStyle paint;
    IRect screen_bounds;
    uint16_t atlas_idx; // index into PathAtlasCache::entries
    int16_t pad_px;
};

struct AtlasStats {
    uint32_t mask_hits = 0;
    uint32_t mask_misses = 0;
    uint32_t sdf_hits = 0;
    uint32_t sdf_misses = 0;
    uint32_t packed_mask_area = 0;
    uint32_t packed_sdf_area = 0;
};

// Path flattening, analytic mask rasterization, and relaxed-SIMD analytic SDF generation
void flatten_path(const VectorPath &path, const Affine2D &ctm, FlatPath &out);
void rasterize_analytic_mask(const FlatPath &fp, int origin_x, int origin_y,
                             int w, int h, bool even_odd, uint8_t *out_r8);
void generate_analytic_sdf_simd(const FlatPath &fp, int origin_x, int origin_y,
                                int w, int h, float dash_period, int16_t *out_q88);

// Path Atlas Cache backed by stb_rect_pack + xxHash + Wasm 3.0 multi-memory slabs
struct PathAtlasCache {
    AtlasEntry entries[MAX_ATLAS_ENTRIES];
    AtlasStats stats;
    void *mask_packer = nullptr;
    void *sdf_packer = nullptr;
    void *mask_nodes = nullptr;
    void *sdf_nodes = nullptr;

    void init();
    uint64_t compute_path_key(const VectorPath &path, const Affine2D &ctm,
                              AtlasKind kind, int w, int h, float dash_period) const;
    int acquire_mask(const VectorPath &path, const Affine2D &ctm,
                     const FlatPath &fp, int origin_x, int origin_y, int w, int h);
    int acquire_sdf(const VectorPath &path, const Affine2D &ctm,
                    const FlatPath &fp, int origin_x, int origin_y, int w, int h,
                    float dash_period);
};

// Deferred tile binner + relaxed-SIMD compositor
struct DeferredRenderer {
    DrawOp ops[MAX_DRAW_OPS];
    uint16_t op_count = 0;
    uint16_t tile_bins[NUM_TILES][48];
    uint16_t tile_counts[NUM_TILES];
    PathAtlasCache atlas;

    void init();
    void submit_path(const VectorPath &path, const Affine2D &ctm,
                     DrawKind kind, const PaintStyle &paint);
    uint64_t render_all_tiles(uint32_t frame_id);
};

// Multi-layer Skia-Graphite vector scene builder
void emit_graphite_scene(DeferredRenderer &renderer, uint32_t frame_id);

} // namespace graphite

// Wasm 3.0 multi-memory slab FFI (resolved by wasm-merge against src/atlas_slabs.wat)
extern "C" {
__attribute__((import_module("atlas_slabs"), import_name("slab_reset")))
void slab_reset(void);

__attribute__((import_module("atlas_slabs"), import_name("mask_atlas_upload_row")))
void mask_atlas_upload_row(int32_t ax, int32_t ay, const uint8_t *src_m0, int32_t w);

__attribute__((import_module("atlas_slabs"), import_name("mask_atlas_fetch_row")))
void mask_atlas_fetch_row(int32_t ax, int32_t ay, uint8_t *dst_m0, int32_t w);

__attribute__((import_module("atlas_slabs"), import_name("sdf_atlas_upload_row")))
void sdf_atlas_upload_row(int32_t ax, int32_t ay, const int16_t *src_m0, int32_t w_px);

__attribute__((import_module("atlas_slabs"), import_name("sdf_atlas_fetch_row")))
void sdf_atlas_fetch_row(int32_t ax, int32_t ay, int16_t *dst_m0, int32_t w_px);

__attribute__((import_module("atlas_slabs"), import_name("fb_commit_tile")))
void fb_commit_tile(int32_t tx, int32_t ty, const uint8_t *src_m0, int32_t tw, int32_t th);

__attribute__((import_module("atlas_slabs"), import_name("fb_read_row")))
void fb_read_row(int32_t y, uint8_t *dst_m0);

__attribute__((import_module("atlas_slabs"), import_name("slabs_digest")))
uint64_t slabs_digest(void);
}
