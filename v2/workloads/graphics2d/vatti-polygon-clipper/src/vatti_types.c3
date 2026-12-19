module vatti_types;

import geom;

const int CLIP_INTERSECTION = 0;
const int CLIP_UNION = 1;
const int CLIP_DIFFERENCE = 2;
const int CLIP_XOR = 3;

const int FILL_NON_ZERO = 0;
const int FILL_EVEN_ODD = 1;
const int FILL_POSITIVE = 2;
const int FILL_NEGATIVE = 3;

const int POLY_SUBJECT = 0;
const int POLY_CLIP = 1;

const int JOIN_MITER = 0;
const int JOIN_ROUND = 1;
const int JOIN_BEVEL = 2;

const int MAX_INPUT_VERTS = 4096;
const int MAX_LOCAL_MINIMA = 2048;
const int MAX_ACTIVE_EDGES = 1024;
const int MAX_SCANBEAM = 4096;
const int MAX_INTERSECTS = 2048;
const int MAX_SLAB_INTERVALS = 512;
const int MAX_OUT_PTS = 32768;
const int MAX_OUT_RECS = 1024;
const int MAX_OUT_POLYS = 512;

struct Vertex {
    long x;
    long y;
    int next;
    int prev;
    short flags; // bit 0 = local min, bit 1 = local max
}

struct LocalMinima {
    int vertex_idx;
    int polytype;
    long y;
}

struct ActiveEdge {
    geom::Point64 bot;
    geom::Point64 top;
    double dx;       // (top.x - bot.x) / (top.y - bot.y)
    double x_bot;    // x at current slab bottom
    double x_top;    // x at current slab top
    int wind_dx;     // +1 = descending-in-ring (left side of CCW), -1 = ascending-in-ring (right side of CCW)
    int polytype;
    int vertex_top;  // next vertex index along this bound
    int dir;         // +1 = follow vertex.next, -1 = follow vertex.prev
    int active;      // 1 = live in AEL, 0 = retired
}

struct IntersectNode {
    int edge1;
    int edge2;
    geom::Point64 pt;
}

struct OutPt {
    long x;
    long y;
    int next;
    int prev;
    int rec_id;
}

struct OutRec {
    int head;     // first OutPt of open chain (incoming point)
    int tail;     // last OutPt of open chain (outgoing point)
    int closed;   // 1 if closed ring
    int alive;    // 1 if active
}

struct SlabInterval {
    long x_left_bot;
    long x_right_bot;
    long x_left_top;
    long x_right_top;
    int left_chain_rec;   // OutRec index attached to left edge (going down: top -> bot)
    int right_chain_rec;  // OutRec index attached to right edge (going up: bot -> top)
}

struct PolySpan {
    int start;
    int count;
    double signed_area;
    geom::Rect64 bounds;
}

struct ClipperWorkspace {
    Vertex[MAX_INPUT_VERTS] verts;
    int num_verts;

    LocalMinima[MAX_LOCAL_MINIMA] lmt;
    int num_lmt;

    ActiveEdge[MAX_ACTIVE_EDGES] ael;
    int num_ael;
    int[MAX_ACTIVE_EDGES] ael_order; // indices into ael, sorted by x
    int[MAX_ACTIVE_EDGES] sel_order; // sorted edge list for intersection detection

    long[MAX_SCANBEAM] sb_heap;
    int sb_len;

    IntersectNode[MAX_INTERSECTS] intersects;
    int num_intersects;

    SlabInterval[MAX_SLAB_INTERVALS] prev_slabs;
    int num_prev_slabs;
    SlabInterval[MAX_SLAB_INTERVALS] curr_slabs;
    int num_curr_slabs;

    OutPt[MAX_OUT_PTS] out_pts;
    int num_out_pts;

    OutRec[MAX_OUT_RECS] out_recs;
    int num_out_recs;

    // Extracted clean output polygons
    geom::Point64[MAX_OUT_PTS] result_pts;
    int num_result_pts;
    PolySpan[MAX_OUT_POLYS] result_polys;
    int num_result_polys;

    // Scratch buffers (kept in linear memory rather than 64 KiB Wasm stack)
    long[MAX_SLAB_INTERVALS] pa;
    long[MAX_SLAB_INTERVALS] pb;
    int[MAX_SLAB_INTERVALS] pL;
    int[MAX_SLAB_INTERVALS] pR;
    long[MAX_SLAB_INTERVALS] qa;
    long[MAX_SLAB_INTERVALS] qb;
    int[MAX_SLAB_INTERVALS] qL;
    int[MAX_SLAB_INTERVALS] qR;
    long[MAX_SLAB_INTERVALS * 4] xs;
    int[MAX_SLAB_INTERVALS * 4] seg_dir;
    int[MAX_SLAB_INTERVALS * 4] seg_head;
    int[MAX_SLAB_INTERVALS * 4] seg_tail;
    char[MAX_OUT_PTS] visited;
    geom::Point64[2048] offset_raw;
    geom::Vec2d[512] offset_norms;

    // Execution statistics
    uint scanbeams_processed;
    uint intersections_found;
    uint outrecs_merged;
}
