module quadtree;

import math3d;
import heightfield;

@nogc nothrow:

enum int MAX_LOD = 3;
enum int PATCH_CELLS = 16; // 17x17 vertices per patch
enum int PATCH_VERTS = PATCH_CELLS + 1;
enum int QT_NODES = 85; // 1 + 4 + 16 + 64
enum int LEAF_GRID = 8; // 8x8 leaf slots

enum ubyte EDGE_N = 1;
enum ubyte EDGE_S = 2;
enum ubyte EDGE_E = 4;
enum ubyte EDGE_W = 8;

struct QTNode {
    int x0;
    int z0;
    int span;
    int stride;
    int level;
    int[4] children; // -1 for leaves
    float min_h;
    float max_h;
    float geom_error;
}

struct SelectedPatch {
    int node_idx;
    int x0;
    int z0;
    int span;
    int stride;
    int level;
    ubyte coarser_edges; // bitmask of EDGE_N/S/E/W where neighbor is coarser
}

struct Quadtree {
    QTNode[QT_NODES] nodes;
    int node_count;
    bool[QT_NODES] is_selected;
    SelectedPatch[64] patches;
    int patch_count;
    ubyte[LEAF_GRID][LEAF_GRID] slot_lod;
    short[LEAF_GRID][LEAF_GRID] slot_node;
}

private float eval_patch_error(const Heightfield* hf, int x0, int z0, int span, int stride, float* out_min, float* out_max) {
    float min_h = 1e9f;
    float max_h = -1e9f;
    float max_err = 0.0f;

    for (int dz = 0; dz <= span; dz++) {
        int gz = z0 + dz;
        for (int dx = 0; dx <= span; dx++) {
            int gx = x0 + dx;
            float h_exact = hf.heights[gz * GRID_SIZE + gx];
            if (h_exact < min_h) min_h = h_exact;
            if (h_exact > max_h) max_h = h_exact;

            if (stride > 1) {
                int cx0 = (dx / stride) * stride;
                int cz0 = (dz / stride) * stride;
                int cx1 = cx0 + stride <= span ? cx0 + stride : span;
                int cz1 = cz0 + stride <= span ? cz0 + stride : span;
                float fx = stride > 0 ? cast(float)(dx - cx0) / cast(float)stride : 0.0f;
                float fz = stride > 0 ? cast(float)(dz - cz0) / cast(float)stride : 0.0f;
                float h00 = hf.heights[(z0 + cz0) * GRID_SIZE + (x0 + cx0)];
                float h10 = hf.heights[(z0 + cz0) * GRID_SIZE + (x0 + cx1)];
                float h01 = hf.heights[(z0 + cz1) * GRID_SIZE + (x0 + cx0)];
                float h11 = hf.heights[(z0 + cz1) * GRID_SIZE + (x0 + cx1)];
                float h_interp = d_lerpf(d_lerpf(h00, h10, fx), d_lerpf(h01, h11, fx), fz);
                float err = d_fabsf(h_exact - h_interp);
                if (err > max_err) max_err = err;
            }
        }
    }
    *out_min = min_h;
    *out_max = max_h;
    return max_err;
}

private int build_node(Quadtree* qt, const Heightfield* hf, int x0, int z0, int span, int level) {
    int idx = qt.node_count++;
    QTNode* n = &qt.nodes[idx];
    n.x0 = x0;
    n.z0 = z0;
    n.span = span;
    n.stride = span / PATCH_CELLS;
    n.level = level;
    n.geom_error = eval_patch_error(hf, x0, z0, span, n.stride, &n.min_h, &n.max_h);

    if (level < MAX_LOD) {
        int half = span >> 1;
        n.children[0] = build_node(qt, hf, x0, z0, half, level + 1);
        n.children[1] = build_node(qt, hf, x0 + half, z0, half, level + 1);
        n.children[2] = build_node(qt, hf, x0, z0 + half, half, level + 1);
        n.children[3] = build_node(qt, hf, x0 + half, z0 + half, half, level + 1);
    } else {
        for (int c = 0; c < 4; c++) n.children[c] = -1;
    }
    return idx;
}

void build_quadtree(Quadtree* qt, const Heightfield* hf) {
    qt.node_count = 0;
    qt.patch_count = 0;
    for (int i = 0; i < QT_NODES; i++) qt.is_selected[i] = false;
    build_node(qt, hf, 0, 0, CELLS, 0);
}

private float aabb_distance(Vec3 p, Vec3 bmin, Vec3 bmax) {
    float dx = p.x < bmin.x ? (bmin.x - p.x) : (p.x > bmax.x ? (p.x - bmax.x) : 0.0f);
    float dy = p.y < bmin.y ? (bmin.y - p.y) : (p.y > bmax.y ? (p.y - bmax.y) : 0.0f);
    float dz = p.z < bmin.z ? (bmin.z - p.z) : (p.z > bmax.z ? (p.z - bmax.z) : 0.0f);
    return d_sqrtf(dx * dx + dy * dy + dz * dz);
}

private void select_recursive(
    Quadtree* qt,
    int node_idx,
    Vec3 cam_pos,
    const ref Frustum fr,
    float proj_scale,
    float pixel_err_thresh
) {
    const QTNode* n = &qt.nodes[node_idx];
    Vec3 bmin = v3(cast(float)n.x0 * CELL_SCALE, n.min_h - 0.5f, cast(float)n.z0 * CELL_SCALE);
    Vec3 bmax = v3(cast(float)(n.x0 + n.span) * CELL_SCALE, n.max_h + 0.5f, cast(float)(n.z0 + n.span) * CELL_SCALE);

    // Frustum cull entirely outside branches, except keep coarse topology consistent if needed
    if (!frustum_aabb_visible(fr, bmin, bmax)) {
        // Still keep culled nodes at coarse level in slot grid? Actually mark unselected for render,
        // or select coarse leaf for restricted balancing and let renderer frustum-cull.
        // Selecting coarse node allows accurate neighbor LOD calculation without holes.
        qt.is_selected[node_idx] = true;
        return;
    }

    if (n.level < MAX_LOD) {
        float dist = aabb_distance(cam_pos, bmin, bmax);
        if (dist < 2.0f) dist = 2.0f;
        float screen_err = (n.geom_error * proj_scale) / dist;
        if (screen_err > pixel_err_thresh) {
            for (int c = 0; c < 4; c++) {
                select_recursive(qt, n.children[c], cam_pos, fr, proj_scale, pixel_err_thresh);
            }
            return;
        }
    }
    qt.is_selected[node_idx] = true;
}

private void fill_slot_grid(Quadtree* qt) {
    for (int sz = 0; sz < LEAF_GRID; sz++) {
        for (int sx = 0; sx < LEAF_GRID; sx++) {
            qt.slot_lod[sz][sx] = 0;
            qt.slot_node[sz][sx] = -1;
        }
    }
    for (int i = 0; i < qt.node_count; i++) {
        if (!qt.is_selected[i]) continue;
        const QTNode* n = &qt.nodes[i];
        int sx0 = n.x0 / PATCH_CELLS;
        int sz0 = n.z0 / PATCH_CELLS;
        int sspan = n.span / PATCH_CELLS;
        for (int dz = 0; dz < sspan; dz++) {
            for (int dx = 0; dx < sspan; dx++) {
                qt.slot_lod[sz0 + dz][sx0 + dx] = cast(ubyte)n.level;
                qt.slot_node[sz0 + dz][sx0 + dx] = cast(short)i;
            }
        }
    }
}

void select_and_balance_lod(
    Quadtree* qt,
    Vec3 cam_pos,
    const ref Frustum fr,
    float proj_scale,
    float pixel_err_thresh
) {
    for (int i = 0; i < QT_NODES; i++) qt.is_selected[i] = false;
    select_recursive(qt, 0, cam_pos, fr, proj_scale, pixel_err_thresh);

    // Restricted quadtree balancing: neighbor LOD difference <= 1
    for (int pass = 0; pass < MAX_LOD; pass++) {
        fill_slot_grid(qt);
        bool split_any = false;
        for (int i = 0; i < qt.node_count; i++) {
            if (!qt.is_selected[i]) continue;
            const QTNode* n = &qt.nodes[i];
            if (n.level >= MAX_LOD) continue;

            int sx0 = n.x0 / PATCH_CELLS;
            int sz0 = n.z0 / PATCH_CELLS;
            int sspan = n.span / PATCH_CELLS;
            bool need_split = false;

            // Check North (sz0 - 1) and South (sz0 + sspan)
            for (int dx = 0; dx < sspan; dx++) {
                if (sz0 > 0 && qt.slot_lod[sz0 - 1][sx0 + dx] > n.level + 1) need_split = true;
                if (sz0 + sspan < LEAF_GRID && qt.slot_lod[sz0 + sspan][sx0 + dx] > n.level + 1) need_split = true;
            }
            // Check West (sx0 - 1) and East (sx0 + sspan)
            for (int dz = 0; dz < sspan; dz++) {
                if (sx0 > 0 && qt.slot_lod[sz0 + dz][sx0 - 1] > n.level + 1) need_split = true;
                if (sx0 + sspan < LEAF_GRID && qt.slot_lod[sz0 + dz][sx0 + sspan] > n.level + 1) need_split = true;
            }

            if (need_split) {
                qt.is_selected[i] = false;
                for (int c = 0; c < 4; c++) {
                    qt.is_selected[n.children[c]] = true;
                }
                split_any = true;
            }
        }
        if (!split_any) break;
    }

    fill_slot_grid(qt);
    qt.patch_count = 0;
    for (int i = 0; i < qt.node_count; i++) {
        if (!qt.is_selected[i]) continue;
        const QTNode* n = &qt.nodes[i];
        Vec3 bmin = v3(cast(float)n.x0 * CELL_SCALE, n.min_h - 0.5f, cast(float)n.z0 * CELL_SCALE);
        Vec3 bmax = v3(cast(float)(n.x0 + n.span) * CELL_SCALE, n.max_h + 0.5f, cast(float)(n.z0 + n.span) * CELL_SCALE);
        if (!frustum_aabb_visible(fr, bmin, bmax)) continue;

        int sx0 = n.x0 / PATCH_CELLS;
        int sz0 = n.z0 / PATCH_CELLS;
        int sspan = n.span / PATCH_CELLS;
        ubyte mask = 0;
        if (sz0 > 0 && qt.slot_lod[sz0 - 1][sx0] < n.level) mask |= EDGE_N;
        if (sz0 + sspan < LEAF_GRID && qt.slot_lod[sz0 + sspan][sx0] < n.level) mask |= EDGE_S;
        if (sx0 + sspan < LEAF_GRID && qt.slot_lod[sz0][sx0 + sspan] < n.level) mask |= EDGE_E;
        if (sx0 > 0 && qt.slot_lod[sz0][sx0 - 1] < n.level) mask |= EDGE_W;

        SelectedPatch* sp = &qt.patches[qt.patch_count++];
        sp.node_idx = i;
        sp.x0 = n.x0;
        sp.z0 = n.z0;
        sp.span = n.span;
        sp.stride = n.stride;
        sp.level = n.level;
        sp.coarser_edges = mask;
    }
}
