module vatti_engine;

import geom;
import vatti_types;

fn void clipper_reset(vatti_types::ClipperWorkspace* ws) {
    ws.num_verts = 0;
    ws.num_lmt = 0;
    ws.num_ael = 0;
    ws.sb_len = 0;
    ws.num_intersects = 0;
    ws.num_prev_slabs = 0;
    ws.num_curr_slabs = 0;
    ws.num_out_pts = 0;
    ws.num_out_recs = 0;
    ws.num_result_pts = 0;
    ws.num_result_polys = 0;
    ws.scanbeams_processed = 0;
    ws.intersections_found = 0;
    ws.outrecs_merged = 0;
}

// Min-heap scanbeam Y queue (ascending sweep from min_y to max_y)
fn void sb_push(vatti_types::ClipperWorkspace* ws, long y) {
    if (ws.sb_len >= vatti_types::MAX_SCANBEAM) return;
    int idx = ws.sb_len++;
    ws.sb_heap[idx] = y;
    while (idx > 0) {
        int parent = (idx - 1) >> 1;
        if (ws.sb_heap[parent] <= ws.sb_heap[idx]) break;
        long tmp = ws.sb_heap[parent];
        ws.sb_heap[parent] = ws.sb_heap[idx];
        ws.sb_heap[idx] = tmp;
        idx = parent;
    }
}

fn long sb_peek(vatti_types::ClipperWorkspace* ws) @inline {
    return ws.sb_heap[0];
}

fn long sb_pop_unique(vatti_types::ClipperWorkspace* ws) {
    long y = ws.sb_heap[0];
    while (ws.sb_len > 0 && ws.sb_heap[0] == y) {
        ws.sb_len--;
        if (ws.sb_len == 0) break;
        ws.sb_heap[0] = ws.sb_heap[ws.sb_len];
        int idx = 0;
        while (true) {
            int l = idx * 2 + 1;
            int r = l + 1;
            int smallest = idx;
            if (l < ws.sb_len && ws.sb_heap[l] < ws.sb_heap[smallest]) smallest = l;
            if (r < ws.sb_len && ws.sb_heap[r] < ws.sb_heap[smallest]) smallest = r;
            if (smallest == idx) break;
            long tmp = ws.sb_heap[idx];
            ws.sb_heap[idx] = ws.sb_heap[smallest];
            ws.sb_heap[smallest] = tmp;
            idx = smallest;
        }
    }
    return y;
}

// Add a closed polygon path into the vertex ring store and detect all Local Minima (LMT)
fn void add_path(vatti_types::ClipperWorkspace* ws, geom::Point64* pts, int count, int polytype) {
    if (count < 3) return;

    // Strip consecutive duplicates
    int start_v = ws.num_verts;
    int added = 0;
    for (int i = 0; i < count; i++) {
        if (ws.num_verts >= vatti_types::MAX_INPUT_VERTS) break;
        if (added > 0) {
            vatti_types::Vertex* prev = &ws.verts[ws.num_verts - 1];
            if (prev.x == pts[i].x && prev.y == pts[i].y) continue;
        }
        vatti_types::Vertex* v = &ws.verts[ws.num_verts++];
        v.x = pts[i].x;
        v.y = pts[i].y;
        v.flags = 0;
        added++;
    }
    // Check wrap-around duplicate
    while (added > 2 &&
           ws.verts[start_v].x == ws.verts[start_v + added - 1].x &&
           ws.verts[start_v].y == ws.verts[start_v + added - 1].y) {
        ws.num_verts--;
        added--;
    }
    if (added < 3) {
        ws.num_verts = start_v;
        return;
    }

    // Link circular doubly-linked vertex ring
    for (int i = 0; i < added; i++) {
        int cur = start_v + i;
        ws.verts[cur].next = start_v + ((i + 1 == added) ? 0 : i + 1);
        ws.verts[cur].prev = start_v + ((i == 0) ? added - 1 : i - 1);
    }

    // Walk ring to detect every local minimum (transition from going down to going up)
    int first_non_horiz = -1;
    for (int i = 0; i < added; i++) {
        int cur = start_v + i;
        int nxt = ws.verts[cur].next;
        if (ws.verts[nxt].y != ws.verts[cur].y) {
            first_non_horiz = cur;
            break;
        }
    }
    if (first_non_horiz < 0) return; // completely flat degenerate polygon

    int prev_dir = ws.verts[ws.verts[first_non_horiz].next].y > ws.verts[first_non_horiz].y ? 1 : -1;
    int cur = ws.verts[first_non_horiz].next;
    for (int step = 0; step < added; step++) {
        int nxt = ws.verts[cur].next;
        long dy = ws.verts[nxt].y - ws.verts[cur].y;
        if (dy != 0) {
            int cur_dir = dy > 0 ? 1 : -1;
            if (prev_dir == -1 && cur_dir == 1) {
                ws.verts[cur].flags |= 1; // LOCAL_MIN
                if (ws.num_lmt < vatti_types::MAX_LOCAL_MINIMA) {
                    ws.lmt[ws.num_lmt].vertex_idx = cur;
                    ws.lmt[ws.num_lmt].polytype = polytype;
                    ws.lmt[ws.num_lmt].y = ws.verts[cur].y;
                    ws.num_lmt++;
                }
            } else if (prev_dir == 1 && cur_dir == -1) {
                ws.verts[cur].flags |= 2; // LOCAL_MAX
            }
            prev_dir = cur_dir;
        }
        cur = nxt;
    }
}

// Sort Local Minima Table by ascending Y (insertion/shell sort)
fn void sort_lmt(vatti_types::ClipperWorkspace* ws) {
    int n = ws.num_lmt;
    for (int gap = n >> 1; gap > 0; gap >>= 1) {
        for (int i = gap; i < n; i++) {
            vatti_types::LocalMinima key = ws.lmt[i];
            int j = i;
            while (j >= gap && ws.lmt[j - gap].y > key.y) {
                ws.lmt[j] = ws.lmt[j - gap];
                j -= gap;
            }
            ws.lmt[j] = key;
        }
    }
}

// Add a non-horizontal edge chain starting from vertex `v_idx` walking in `dir` (+1=next, -1=prev)
// Skipping any initial horizontal edges at `y_start`.
fn void spawn_bound(vatti_types::ClipperWorkspace* ws, int v_idx, int dir, int polytype, int wind_dx) {
    int cur = v_idx;
    long y0 = ws.verts[cur].y;
    int safety = 0;
    while (safety++ < 4096) {
        int nxt = (dir > 0) ? ws.verts[cur].next : ws.verts[cur].prev;
        if (ws.verts[nxt].y > y0) {
            // Found ascending non-horizontal segment cur -> nxt
            if (ws.num_ael >= vatti_types::MAX_ACTIVE_EDGES) return;
            int eid = ws.num_ael++;
            vatti_types::ActiveEdge* e = &ws.ael[eid];
            e.bot.x = ws.verts[cur].x;
            e.bot.y = ws.verts[cur].y;
            e.top.x = ws.verts[nxt].x;
            e.top.y = ws.verts[nxt].y;
            e.dx = (double)(e.top.x - e.bot.x) / (double)(e.top.y - e.bot.y);
            e.x_bot = (double)e.bot.x;
            e.x_top = (double)e.top.x;
            e.wind_dx = wind_dx;
            e.polytype = polytype;
            e.vertex_top = nxt;
            e.dir = dir;
            e.active = 1;
            sb_push(ws, e.top.y);
            return;
        } else if (ws.verts[nxt].y < y0) {
            return; // turned downward
        }
        cur = nxt;
        if (cur == v_idx) return;
    }
}

fn double edge_x_at(vatti_types::ActiveEdge* e, long y) @inline {
    if (y == e.bot.y) return (double)e.bot.x;
    if (y == e.top.y) return (double)e.top.x;
    return (double)e.bot.x + e.dx * (double)(y - e.bot.y);
}

fn bool fill_inside(int w, int fill_rule) @inline {
    switch (fill_rule) {
        case vatti_types::FILL_EVEN_ODD: return (w & 1) != 0;
        case vatti_types::FILL_NON_ZERO: return w != 0;
        case vatti_types::FILL_POSITIVE: return w > 0;
        case vatti_types::FILL_NEGATIVE: return w < 0;
        default: return w != 0;
    }
}

fn bool clip_in_result(int sw, int cw, int clip_type, int fill_rule) @inline {
    bool in_s = fill_inside(sw, fill_rule);
    bool in_c = fill_inside(cw, fill_rule);
    switch (clip_type) {
        case vatti_types::CLIP_INTERSECTION: return in_s && in_c;
        case vatti_types::CLIP_UNION: return in_s || in_c;
        case vatti_types::CLIP_DIFFERENCE: return in_s && !in_c;
        case vatti_types::CLIP_XOR: return in_s != in_c;
        default: return in_s && in_c;
    }
}

fn int alloc_out_pt(vatti_types::ClipperWorkspace* ws, long x, long y) @inline {
    if (ws.num_out_pts >= vatti_types::MAX_OUT_PTS) return -1;
    int id = ws.num_out_pts++;
    ws.out_pts[id].x = x;
    ws.out_pts[id].y = y;
    ws.out_pts[id].next = -1;
    ws.out_pts[id].prev = -1;
    ws.out_pts[id].rec_id = 0;
    return id;
}

fn void link_pts(vatti_types::ClipperWorkspace* ws, int from_pt, int to_pt) @inline {
    if (from_pt < 0 || to_pt < 0) return;
    ws.out_pts[from_pt].next = to_pt;
    ws.out_pts[to_pt].prev = from_pt;
}

// Stitch the horizontal boundary between prev_slabs (just below y0) and curr_slabs (just above y0).
// Every slab interval carries:
//   - left_chain_rec  = OutPt index of left edge at its top (for prev) or bottom (for curr)
//   - right_chain_rec = OutPt index of right edge at its top (for prev) or bottom (for curr)
// Specifically:
//   For prev_slabs[i]: left_pt (HEAD, outgoing down), right_pt (TAIL, incoming from below).
//   For curr_slabs[j]: left_pt (TAIL, incoming from above), right_pt (HEAD, outgoing up).
fn void stitch_scanline(vatti_types::ClipperWorkspace* ws, long y0) {
    // 1. Clean zero-width peaks in prev_slabs and coalesce touching prev intervals
    int np = 0;

    for (int i = 0; i < ws.num_prev_slabs; i++) {
        long a = ws.prev_slabs[i].x_left_top;
        long b = ws.prev_slabs[i].x_right_top;
        int lpt = ws.prev_slabs[i].left_chain_rec;
        int rpt = ws.prev_slabs[i].right_chain_rec;
        if (b <= a) {
            // Zero-width peak closes directly
            link_pts(ws, rpt, lpt);
            ws.outrecs_merged++;
            continue;
        }
        if (np > 0 && ws.pb[np - 1] >= a) {
            // Coalesce touching previous intervals
            link_pts(ws, ws.pR[np - 1], lpt);
            ws.pb[np - 1] = b;
            ws.pR[np - 1] = rpt;
            ws.outrecs_merged++;
        } else {
            ws.pa[np] = a;
            ws.pb[np] = b;
            ws.pL[np] = lpt;
            ws.pR[np] = rpt;
            np++;
        }
    }

    // 2. Clean zero-width valleys in curr_slabs and coalesce touching curr intervals
    int nq = 0;

    for (int j = 0; j < ws.num_curr_slabs; j++) {
        long c = ws.curr_slabs[j].x_left_bot;
        long d = ws.curr_slabs[j].x_right_bot;
        int lpt = ws.curr_slabs[j].left_chain_rec;
        int rpt = ws.curr_slabs[j].right_chain_rec;
        if (d <= c) {
            // Zero-width valley opens directly
            link_pts(ws, lpt, rpt);
            ws.outrecs_merged++;
            continue;
        }
        if (nq > 0 && ws.qb[nq - 1] >= c) {
            // Coalesce touching current intervals
            link_pts(ws, lpt, ws.qR[nq - 1]);
            ws.qb[nq - 1] = d;
            ws.qR[nq - 1] = rpt;
            ws.outrecs_merged++;
        } else {
            ws.qa[nq] = c;
            ws.qb[nq] = d;
            ws.qL[nq] = lpt;
            ws.qR[nq] = rpt;
            nq++;
        }
    }

    if (np == 0 && nq == 0) return;

    // 3. Collect all sorted unique critical X coordinates from pa, pb, qa, qb
    int nx = 0;
    for (int i = 0; i < np; i++) {
        ws.xs[nx++] = ws.pa[i];
        ws.xs[nx++] = ws.pb[i];
    }
    for (int j = 0; j < nq; j++) {
        ws.xs[nx++] = ws.qa[j];
        ws.xs[nx++] = ws.qb[j];
    }
    // Insertion sort xs
    for (int i = 1; i < nx; i++) {
        long key = ws.xs[i];
        int k = i;
        while (k > 0 && ws.xs[k - 1] > key) {
            ws.xs[k] = ws.xs[k - 1];
            k--;
        }
        ws.xs[k] = key;
    }
    // Deduplicate xs
    int ulen = 0;
    for (int i = 0; i < nx; i++) {
        if (ulen == 0 || ws.xs[i] != ws.xs[ulen - 1]) {
            ws.xs[ulen++] = ws.xs[i];
        }
    }

    // 4. Allocate directed horizontal boundary segments on each elementary interval (xs[k], xs[k+1])
    int pi = 0;
    int qi = 0;
    for (int k = 0; k < ulen - 1; k++) {
        long x0 = ws.xs[k];
        long x1 = ws.xs[k + 1];
        while (pi < np && ws.pb[pi] <= x0) pi++;
        while (qi < nq && ws.qb[qi] <= x0) qi++;
        bool in_p = (pi < np && ws.pa[pi] <= x0 && ws.pb[pi] >= x1);
        bool in_q = (qi < nq && ws.qa[qi] <= x0 && ws.qb[qi] >= x1);
        if (!in_p && in_q) {
            ws.seg_dir[k] = 1; // RIGHT: x0 -> x1
            int h = alloc_out_pt(ws, x0, y0);
            int t = alloc_out_pt(ws, x1, y0);
            link_pts(ws, h, t);
            ws.seg_head[k] = h;
            ws.seg_tail[k] = t;
        } else if (in_p && !in_q) {
            ws.seg_dir[k] = -1; // LEFT: x1 -> x0
            int h = alloc_out_pt(ws, x1, y0);
            int t = alloc_out_pt(ws, x0, y0);
            link_pts(ws, h, t);
            ws.seg_head[k] = h;
            ws.seg_tail[k] = t;
        } else {
            ws.seg_dir[k] = 0;
            ws.seg_head[k] = -1;
            ws.seg_tail[k] = -1;
        }
    }

    // 5. Link all incident half-edges at each critical point xs[k]
    int p_idx_l = 0;
    int p_idx_r = 0;
    int q_idx_l = 0;
    int q_idx_r = 0;
    for (int k = 0; k < ulen; k++) {
        long xk = ws.xs[k];
        while (p_idx_l < np && ws.pa[p_idx_l] < xk) p_idx_l++;
        while (p_idx_r < np && ws.pb[p_idx_r] < xk) p_idx_r++;
        while (q_idx_l < nq && ws.qa[q_idx_l] < xk) q_idx_l++;
        while (q_idx_r < nq && ws.qb[q_idx_r] < xk) q_idx_r++;

        int has_pL = (p_idx_l < np && ws.pa[p_idx_l] == xk) ? ws.pL[p_idx_l] : -1; // OUT down
        int has_pR = (p_idx_r < np && ws.pb[p_idx_r] == xk) ? ws.pR[p_idx_r] : -1; // IN from below
        int has_qL = (q_idx_l < nq && ws.qa[q_idx_l] == xk) ? ws.qL[q_idx_l] : -1; // IN from above
        int has_qR = (q_idx_r < nq && ws.qb[q_idx_r] == xk) ? ws.qR[q_idx_r] : -1; // OUT up

        int h_from_left  = (k > 0 && ws.seg_dir[k - 1] == 1)  ? ws.seg_tail[k - 1] : -1; // IN
        int h_to_left    = (k > 0 && ws.seg_dir[k - 1] == -1) ? ws.seg_head[k - 1] : -1; // OUT
        int h_to_right   = (k < ulen - 1 && ws.seg_dir[k] == 1)  ? ws.seg_head[k] : -1;  // OUT
        int h_from_right = (k < ulen - 1 && ws.seg_dir[k] == -1) ? ws.seg_tail[k] : -1;  // IN

        // Pinch Case 1: BL & TR active (pR, qL incoming; h_to_left, h_to_right outgoing)
        if (has_pR >= 0 && has_qL >= 0 && h_to_left >= 0 && h_to_right >= 0) {
            link_pts(ws, has_pR, h_to_left);
            link_pts(ws, has_qL, h_to_right);
            continue;
        }
        // Pinch Case 2: BR & TL active (h_from_left, h_from_right incoming; pL, qR outgoing)
        if (has_pL >= 0 && has_qR >= 0 && h_from_left >= 0 && h_from_right >= 0) {
            link_pts(ws, h_from_left, has_qR);
            link_pts(ws, h_from_right, has_pL);
            continue;
        }

        // All other 14 quadrant configurations have at most 1 incoming and 1 outgoing
        int in_pt = -1;
        if (has_pR >= 0) {
            in_pt = has_pR;
        } else if (has_qL >= 0) {
            in_pt = has_qL;
        } else if (h_from_left >= 0) {
            in_pt = h_from_left;
        } else if (h_from_right >= 0) {
            in_pt = h_from_right;
        }

        int out_pt = -1;
        if (has_pL >= 0) {
            out_pt = has_pL;
        } else if (has_qR >= 0) {
            out_pt = has_qR;
        } else if (h_to_right >= 0) {
            out_pt = h_to_right;
        } else if (h_to_left >= 0) {
            out_pt = h_to_left;
        }

        if (in_pt >= 0 && out_pt >= 0) {
            link_pts(ws, in_pt, out_pt);
        }
    }
}

// Extract closed, cleaned polygons from the circular OutPt graph
fn void extract_polygons(vatti_types::ClipperWorkspace* ws) {
    for (int i = 0; i < ws.num_out_pts; i++) ws.visited[i] = 0;

    for (int i = 0; i < ws.num_out_pts; i++) {
        if (ws.visited[i] != 0 || ws.out_pts[i].next < 0) continue;

        int poly_start = ws.num_result_pts;
        int cur = i;
        int steps = 0;
        bool closed = false;
        while (cur >= 0 && steps < ws.num_out_pts + 2) {
            if (ws.visited[cur] != 0) {
                if (cur == i) closed = true;
                break;
            }
            ws.visited[cur] = 1;
            long x = ws.out_pts[cur].x;
            long y = ws.out_pts[cur].y;

            // Skip consecutive identical vertices
            int cur_len = ws.num_result_pts - poly_start;
            if (cur_len == 0 ||
                ws.result_pts[ws.num_result_pts - 1].x != x ||
                ws.result_pts[ws.num_result_pts - 1].y != y) {
                if (ws.num_result_pts < vatti_types::MAX_OUT_PTS) {
                    ws.result_pts[ws.num_result_pts].x = x;
                    ws.result_pts[ws.num_result_pts].y = y;
                    ws.num_result_pts++;
                }
            }
            cur = ws.out_pts[cur].next;
            steps++;
        }

        if (!closed) {
            ws.num_result_pts = poly_start;
            continue;
        }

        int cnt = ws.num_result_pts - poly_start;
        // Strip wrap-around duplicate
        while (cnt > 2 &&
               ws.result_pts[poly_start].x == ws.result_pts[poly_start + cnt - 1].x &&
               ws.result_pts[poly_start].y == ws.result_pts[poly_start + cnt - 1].y) {
            cnt--;
            ws.num_result_pts--;
        }

        // Remove strictly collinear intermediate vertices
        if (cnt >= 3) {
            int w = 0;
            for (int k = 0; k < cnt; k++) {
                geom::Point64 p_prev = ws.result_pts[poly_start + ((k == 0) ? cnt - 1 : k - 1)];
                geom::Point64 p_cur = ws.result_pts[poly_start + k];
                geom::Point64 p_next = ws.result_pts[poly_start + ((k + 1 == cnt) ? 0 : k + 1)];
                double cr = geom::cross_f64(p_prev, p_cur, p_next);
                if (geom::abs_f64(cr) > 0.5) {
                    ws.result_pts[poly_start + w++] = p_cur;
                }
            }
            cnt = w;
            ws.num_result_pts = poly_start + cnt;
        }

        if (cnt < 3 || ws.num_result_polys >= vatti_types::MAX_OUT_POLYS) {
            ws.num_result_pts = poly_start;
            continue;
        }

        geom::Rect64 bounds;
        double area = geom::poly_area_and_bounds_simd(&ws.result_pts[poly_start], cnt, &bounds);
        if (geom::abs_f64(area) < 1.0) {
            ws.num_result_pts = poly_start;
            continue;
        }

        vatti_types::PolySpan* sp = &ws.result_polys[ws.num_result_polys++];
        sp.start = poly_start;
        sp.count = cnt;
        sp.signed_area = area;
        sp.bounds = bounds;
    }
}

// Main Vatti Scanbeam Execution Engine
fn void execute(vatti_types::ClipperWorkspace* ws, int clip_type, int fill_rule) {
    ws.num_ael = 0;
    ws.sb_len = 0;
    ws.num_prev_slabs = 0;
    ws.num_curr_slabs = 0;
    ws.num_out_pts = 0;
    ws.num_result_pts = 0;
    ws.num_result_polys = 0;

    if (ws.num_lmt == 0) return;
    sort_lmt(ws);

    for (int i = 0; i < ws.num_lmt; i++) {
        sb_push(ws, ws.lmt[i].y);
    }

    int lmt_cursor = 0;
    while (ws.sb_len > 0) {
        long bot_y = sb_pop_unique(ws);
        ws.scanbeams_processed++;

        // 1. Insert all Local Minima at bot_y into AEL
        while (lmt_cursor < ws.num_lmt && ws.lmt[lmt_cursor].y == bot_y) {
            int vidx = ws.lmt[lmt_cursor].vertex_idx;
            int ptype = ws.lmt[lmt_cursor].polytype;
            // Forward bound goes upward in ring order -> right side of CCW -> wind_dx = -1
            spawn_bound(ws, vidx, 1, ptype, -1);
            // Backward bound goes upward in reverse ring order -> left side of CCW -> wind_dx = +1
            spawn_bound(ws, vidx, -1, ptype, 1);
            lmt_cursor++;
        }

        // Gather all currently active edges
        int live_cnt = 0;
        for (int i = 0; i < ws.num_ael; i++) {
            if (ws.ael[i].active != 0) {
                ws.ael_order[live_cnt++] = i;
            }
        }

        if (live_cnt == 0 || ws.sb_len == 0) {
            // Close any remaining previous slabs at bot_y
            ws.num_curr_slabs = 0;
            stitch_scanline(ws, bot_y);
            ws.num_prev_slabs = 0;
            if (ws.sb_len == 0) break;
            continue;
        }

        // 2. Peek next scanbeam top_y and check for edge intersections inside (bot_y, top_y)
        long top_y = sb_peek(ws);
        if (top_y <= bot_y) continue;

        // Evaluate x_bot and x_top for every active edge and sort AEL by (x_bot, dx)
        for (int i = 0; i < live_cnt; i++) {
            vatti_types::ActiveEdge* e = &ws.ael[ws.ael_order[i]];
            e.x_bot = edge_x_at(e, bot_y);
            e.x_top = edge_x_at(e, top_y);
        }

        // Insertion sort ael_order by (x_bot, dx)
        for (int i = 1; i < live_cnt; i++) {
            int key = ws.ael_order[i];
            double kx = ws.ael[key].x_bot;
            double kdx = ws.ael[key].dx;
            int j = i;
            while (j > 0) {
                int prev = ws.ael_order[j - 1];
                double px = ws.ael[prev].x_bot;
                double pdx = ws.ael[prev].dx;
                if (px < kx - 1e-6) break;
                if (geom::abs_f64(px - kx) <= 1e-6 && pdx <= kdx) break;
                ws.ael_order[j] = prev;
                j--;
            }
            ws.ael_order[j] = key;
        }

        // 3. Build Intersect List via Sorted Edge List (SEL) inversion detection
        //    If any pair crosses strictly inside (bot_y, top_y), find the lowest crossing y_cross
        //    and push y_cross onto the scanbeam so the slab subdivides cleanly!
        for (int i = 0; i < live_cnt; i++) {
            ws.sel_order[i] = ws.ael_order[i];
        }
        long earliest_cross_y = top_y;
        bool found_interior_cross = false;

        // Bubble-sort SEL by x_top to detect all crossing inversions
        bool swapped = true;
        while (swapped) {
            swapped = false;
            for (int i = 0; i + 1 < live_cnt; i++) {
                int e1_idx = ws.sel_order[i];
                int e2_idx = ws.sel_order[i + 1];
                vatti_types::ActiveEdge* e1 = &ws.ael[e1_idx];
                vatti_types::ActiveEdge* e2 = &ws.ael[e2_idx];
                if (e1.x_top > e2.x_top + 1e-6) {
                    // Inversion -> edges cross inside [bot_y, top_y]!
                    geom::Point64 ipt;
                    if (geom::intersect_segments(e1.bot, e1.top, e2.bot, e2.top, &ipt)) {
                        ws.intersections_found++;
                        if (ipt.y > bot_y && ipt.y < earliest_cross_y) {
                            earliest_cross_y = ipt.y;
                            found_interior_cross = true;
                        }
                    }
                    ws.sel_order[i] = e2_idx;
                    ws.sel_order[i + 1] = e1_idx;
                    swapped = true;
                }
            }
        }

        if (found_interior_cross) {
            sb_push(ws, earliest_cross_y);
            top_y = earliest_cross_y;
            for (int i = 0; i < live_cnt; i++) {
                vatti_types::ActiveEdge* e = &ws.ael[ws.ael_order[i]];
                e.x_top = edge_x_at(e, top_y);
            }
        }

        // Re-sort AEL strictly by midpoint x_mid = 0.5*(x_bot + x_top) so slab order is crossing-free!
        for (int i = 1; i < live_cnt; i++) {
            int key = ws.ael_order[i];
            double km = 0.5 * (ws.ael[key].x_bot + ws.ael[key].x_top);
            int j = i;
            while (j > 0) {
                int prev = ws.ael_order[j - 1];
                double pm = 0.5 * (ws.ael[prev].x_bot + ws.ael[prev].x_top);
                if (pm <= km) break;
                ws.ael_order[j] = prev;
                j--;
            }
            ws.ael_order[j] = key;
        }

        // 4. Sweep left-to-right across sorted AEL to compute winding numbers & contributing slabs
        int sw = 0;
        int cw = 0;
        bool in_open_slab = false;
        long open_x_bot = 0;
        long open_x_top = 0;
        ws.num_curr_slabs = 0;

        for (int i = 0; i < live_cnt; i++) {
            vatti_types::ActiveEdge* e = &ws.ael[ws.ael_order[i]];
            bool before_in = clip_in_result(sw, cw, clip_type, fill_rule);
            if (e.polytype == vatti_types::POLY_SUBJECT) {
                sw += e.wind_dx;
            } else {
                cw += e.wind_dx;
            }
            bool after_in = clip_in_result(sw, cw, clip_type, fill_rule);

            if (!before_in && after_in) {
                // Contributing LEFT boundary opens a slab interval
                open_x_bot = geom::round_i64(e.x_bot);
                open_x_top = geom::round_i64(e.x_top);
                in_open_slab = true;
            } else if (before_in && !after_in && in_open_slab) {
                // Contributing RIGHT boundary closes the slab interval
                long r_bot = geom::round_i64(e.x_bot);
                long r_top = geom::round_i64(e.x_top);
                if (r_bot < open_x_bot) r_bot = open_x_bot;
                if (r_top < open_x_top) r_top = open_x_top;

                if (ws.num_curr_slabs < vatti_types::MAX_SLAB_INTERVALS) {
                    // Allocate directed left edge (top -> bot) and right edge (bot -> top)
                    int l_top_pt = alloc_out_pt(ws, open_x_top, top_y);
                    int l_bot_pt = alloc_out_pt(ws, open_x_bot, bot_y);
                    link_pts(ws, l_top_pt, l_bot_pt);

                    int r_bot_pt = alloc_out_pt(ws, r_bot, bot_y);
                    int r_top_pt = alloc_out_pt(ws, r_top, top_y);
                    link_pts(ws, r_bot_pt, r_top_pt);

                    vatti_types::SlabInterval* sl = &ws.curr_slabs[ws.num_curr_slabs++];
                    sl.x_left_bot = open_x_bot;
                    sl.x_right_bot = r_bot;
                    sl.x_left_top = open_x_top;
                    sl.x_right_top = r_top;
                    // For stitch_scanline at bot_y: curr uses bottom endpoints!
                    sl.left_chain_rec = l_bot_pt;
                    sl.right_chain_rec = r_bot_pt;
                }
                in_open_slab = false;
            }
        }

        // 5. Stitch horizontal boundary at y = bot_y between prev_slabs and curr_slabs
        stitch_scanline(ws, bot_y);

        // 6. Promote curr_slabs -> prev_slabs (swapping chain handles to their TOP endpoints for next scanline!)
        ws.num_prev_slabs = ws.num_curr_slabs;
        for (int i = 0; i < ws.num_curr_slabs; i++) {
            ws.prev_slabs[i] = ws.curr_slabs[i];
            // l_top_pt is l_bot_pt - 1, r_top_pt is r_bot_pt + 1
            ws.prev_slabs[i].left_chain_rec = ws.curr_slabs[i].left_chain_rec - 1;
            ws.prev_slabs[i].right_chain_rec = ws.curr_slabs[i].right_chain_rec + 1;
        }

        // 7. Advance edges whose top.y == top_y to their next polygon segment along the bound
        for (int i = 0; i < ws.num_ael; i++) {
            vatti_types::ActiveEdge* e = &ws.ael[i];
            if (e.active == 0) continue;
            if (e.top.y > top_y) continue;

            // Advance along vertex chain from e.vertex_top in direction e.dir
            int cur_v = e.vertex_top;
            long cur_y = ws.verts[cur_v].y;
            bool advanced = false;
            int safety = 0;
            while (safety++ < 4096) {
                int nxt_v = (e.dir > 0) ? ws.verts[cur_v].next : ws.verts[cur_v].prev;
                if (ws.verts[nxt_v].y > cur_y) {
                    e.bot.x = ws.verts[cur_v].x;
                    e.bot.y = ws.verts[cur_v].y;
                    e.top.x = ws.verts[nxt_v].x;
                    e.top.y = ws.verts[nxt_v].y;
                    e.dx = (double)(e.top.x - e.bot.x) / (double)(e.top.y - e.bot.y);
                    e.vertex_top = nxt_v;
                    sb_push(ws, e.top.y);
                    advanced = true;
                    break;
                } else if (ws.verts[nxt_v].y < cur_y) {
                    break; // Reached LOCAL_MAX!
                }
                cur_v = nxt_v;
                if (cur_v == e.vertex_top) break;
            }
            if (!advanced) {
                e.active = 0;
            }
        }
    }

    extract_polygons(ws);
}
