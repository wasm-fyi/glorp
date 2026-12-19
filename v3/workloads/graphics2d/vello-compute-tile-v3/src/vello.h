#ifndef VELLO_COMPUTE_TILE_H
#define VELLO_COMPUTE_TILE_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"

#define VELLO_WIDTH       256u
#define VELLO_HEIGHT      256u
#define VELLO_TILE_W      4u
#define VELLO_TILE_H      4u
#define VELLO_WIDE_W      128u
#define VELLO_WIDE_H      4u
#define VELLO_TILES_X     (VELLO_WIDTH / VELLO_TILE_W)
#define VELLO_TILES_Y     (VELLO_HEIGHT / VELLO_TILE_H)
#define VELLO_WIDES_X     (VELLO_WIDTH / VELLO_WIDE_W)
#define VELLO_WIDES_Y     (VELLO_HEIGHT / VELLO_WIDE_H)
#define VELLO_MAX_STOPS   6u
#define VELLO_MAX_LAYERS  6u

typedef struct {
    float x;
    float y;
} Vec2;

typedef struct {
    /* [ a c tx ]
     * [ b d ty ] */
    float a, b, c, d, tx, ty;
} Affine2D;

typedef enum {
    CMD_MOVE  = 0,
    CMD_LINE  = 1,
    CMD_QUAD  = 2,
    CMD_CUBIC = 3,
    CMD_CLOSE = 4
} PathTag;

typedef struct {
    uint8_t tag;
    Vec2 p1;
    Vec2 p2;
    Vec2 p3;
} PathCmd;

typedef enum {
    FILL_NONZERO = 0,
    FILL_EVENODD = 1
} FillRule;

typedef enum {
    BLEND_SRC_OVER = 0,
    BLEND_MULTIPLY = 1,
    BLEND_SCREEN   = 2,
    BLEND_PLUS     = 3
} BlendMode;

typedef enum {
    PAINT_SOLID       = 0,
    PAINT_LINEAR_GRAD = 1,
    PAINT_RADIAL_GRAD = 2
} PaintKind;

typedef struct {
    float offset;
    float r, g, b, a; /* straight RGBA [0,1] */
} ColorStop;

typedef struct {
    uint8_t kind;
    uint8_t stop_count;
    uint8_t opaque; /* 1 if all stops have a >= 0.999 */
    float r, g, b, a; /* premultiplied RGBA for solid */
    Vec2 p0;
    Vec2 p1;
    float radius0;
    float radius1;
    ColorStop stops[VELLO_MAX_STOPS];
} Paint;

typedef enum {
    JOIN_BEVEL = 0,
    JOIN_MITER = 1
} LineJoin;

typedef enum {
    CAP_BUTT   = 0,
    CAP_SQUARE = 1
} LineCap;

typedef struct {
    float width;
    float miter_limit;
    uint8_t join;
    uint8_t cap;
} StrokeStyle;

typedef enum {
    SCENE_FILL       = 0,
    SCENE_STROKE     = 1,
    SCENE_PUSH_LAYER = 2,
    SCENE_POP_LAYER  = 3
} SceneOpKind;

typedef struct {
    uint8_t kind;
    uint8_t fill_rule;
    uint8_t blend_mode;
    uint8_t has_clip;
    uint32_t cmd_start;
    uint32_t cmd_count;
    uint32_t paint_idx;
    float layer_alpha;
    Affine2D xform;
    StrokeStyle stroke;
} SceneOp;

typedef struct {
    PathCmd *cmds;
    uint32_t cmd_len;
    uint32_t cmd_cap;

    Paint *paints;
    uint32_t paint_len;
    uint32_t paint_cap;

    SceneOp *ops;
    uint32_t op_len;
    uint32_t op_cap;
} Scene;

/* Stage 1 output: oriented monotonic line segment (y0 <= y1) */
typedef struct {
    float x0, y0;
    float x1, y1;
    int8_t dir; /* +1 downward, -1 upward */
} LineSeg;

typedef struct {
    LineSeg *segs;
    uint32_t len;
    uint32_t cap;
} LineBuf;

/* Stage 2 output: tile-segment crossing for radix binning */
typedef struct {
    uint32_t tile_key; /* (ty << 16) | tx */
    uint32_t seg_idx;
} TileCrossing;

/* Stage 3 output: sparse strip with 4-row column coverages and backdrop delta */
typedef struct {
    uint16_t x;          /* pixel x start (multiple of 4) */
    uint16_t y;          /* tile row index (pixel y = y * 4) */
    uint32_t col_offset; /* byte offset into alpha_buf (4 bytes per pixel col) */
    uint16_t col_len;    /* number of pixel columns (multiple of 4) */
    int16_t  winding;    /* backdrop winding entering this strip (used for interior fill) */
    uint8_t  fill_gap;   /* 1 if gap before this strip should be filled solid */
    uint16_t gap_x0;     /* pixel x start of solid interior gap before this strip */
    uint16_t gap_x1;     /* pixel x end of solid interior gap before this strip */
} Strip;

typedef struct {
    Strip *strips;
    uint32_t strip_len;
    uint32_t strip_cap;

    uint8_t *alphas; /* 4 bytes per pixel column */
    uint32_t alpha_len;
    uint32_t alpha_cap;
} StripBuf;

/* Stage 4: WideTile coarse command list */
typedef enum {
    WCMD_FILL       = 0, /* solid/gradient span [x0, x1) across all 4 rows */
    WCMD_STRIP      = 1, /* sparse strip with per-pixel alpha mask */
    WCMD_PUSH_LAYER = 2,
    WCMD_POP_LAYER  = 3
} WideCmdKind;

typedef struct {
    uint8_t kind;
    uint8_t blend_mode;
    uint16_t x0;
    uint16_t x1;
    uint32_t paint_idx;
    uint32_t alpha_offset; /* into coarse global alpha pool */
    float layer_alpha;
} WideCmd;

typedef struct {
    WideCmd *cmds;
    uint32_t len;
    uint32_t cap;
    float bg_r, bg_g, bg_b, bg_a;
} WideTile;

typedef struct {
    WideTile tiles[VELLO_WIDES_Y][VELLO_WIDES_X];
    uint8_t *alpha_pool;
    uint32_t alpha_len;
    uint32_t alpha_cap;
    uint64_t total_segs;
    uint64_t total_crossings;
    uint64_t total_strips;
    uint64_t total_wide_cmds;
    uint64_t culled_cmds;
} CoarseCtx;

/* Affine helpers */
static inline Affine2D affine_identity(void) {
    Affine2D m = {1.0f, 0.0f, 0.0f, 1.0f, 0.0f, 0.0f};
    return m;
}
static inline Affine2D affine_translate(float tx, float ty) {
    Affine2D m = {1.0f, 0.0f, 0.0f, 1.0f, tx, ty};
    return m;
}
static inline Affine2D affine_scale(float sx, float sy) {
    Affine2D m = {sx, 0.0f, 0.0f, sy, 0.0f, 0.0f};
    return m;
}
Affine2D affine_rotate(float rad);
Affine2D affine_mul(Affine2D lhs, Affine2D rhs);
static inline Vec2 affine_apply(Affine2D m, Vec2 p) {
    Vec2 r;
    r.x = m.a * p.x + m.c * p.y + m.tx;
    r.y = m.b * p.x + m.d * p.y + m.ty;
    return r;
}

/* Scene construction (src/scene.c) */
void scene_init(Scene *s);
uint32_t scene_add_paint_solid(Scene *s, float r, float g, float b, float a);
uint32_t scene_add_paint_linear(Scene *s, Vec2 p0, Vec2 p1, const ColorStop *stops, uint32_t nstops);
uint32_t scene_add_paint_radial(Scene *s, Vec2 c0, float r0, Vec2 c1, float r1, const ColorStop *stops, uint32_t nstops);
void scene_build_frame(Scene *s, uint32_t frame_idx);

/* Stage 1: Flattening & stroking (src/flatten.c) */
void linebuf_init(LineBuf *lb);
void linebuf_clear(LineBuf *lb);
void vello_flatten_fill(const PathCmd *cmds, uint32_t count, Affine2D xform, LineBuf *out);
void vello_flatten_stroke(const PathCmd *cmds, uint32_t count, Affine2D xform, StrokeStyle style, LineBuf *out);

/* Stage 2 & 3: Tile binning, analytical coverage, backdrop prefix sum & strips (src/tile_strip.c) */
void stripbuf_init(StripBuf *sb);
void stripbuf_clear(StripBuf *sb);
uint32_t vello_render_strips(const LineBuf *lb, FillRule rule, StripBuf *out_strips, uint64_t *out_crossings);

/* Stage 4: Coarse wide-tile binning & occlusion culling (src/coarse.c) */
void coarse_init(CoarseCtx *ctx, float bg_r, float bg_g, float bg_b, float bg_a);
void coarse_emit_scene(CoarseCtx *ctx, const Scene *scene);

/* Stage 5: Fine relaxed-SIMD compositor & rasterizer (src/fine.c) */
void vello_fine_render(const CoarseCtx *ctx, const Scene *scene, uint8_t *rgba_out);

/* Branch-hinted & extended-const WAT kernels (src/strip_hints.wat) */
extern uint32_t vello_classify_wide_cmd(uint32_t is_opaque, uint32_t x0, uint32_t x1, uint32_t wide_w, uint32_t layer_depth);
extern uint32_t vello_strip_visible_mask(const uint8_t *alpha_cols, uint32_t col_count);
extern uint32_t vello_extconst_salt(void);

#endif /* VELLO_COMPUTE_TILE_H */
