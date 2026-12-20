#include "quadtree.h"
#include "glorp_shim.h"
#include <string.h>

static int32_t alloc_node(Quadtree *qt, double cx, double cy, double half) {
    if (qt->node_count >= qt->node_cap) {
        int32_t new_cap = qt->node_cap * 2;
        QtNode *next = (QtNode *)glorp_realloc(qt->nodes, (size_t)new_cap * sizeof(QtNode));
        if (!next) return -1;
        qt->nodes = next;
        qt->node_cap = new_cap;
    }
    int32_t idx = qt->node_count++;
    QtNode *n = &qt->nodes[idx];
    n->cx = cx;
    n->cy = cy;
    n->half = half;
    n->count = 0;
    n->overflow = NULL;
    n->overflow_len = 0;
    n->overflow_cap = 0;
    n->child[0] = n->child[1] = n->child[2] = n->child[3] = -1;
    return idx;
}

void qt_init(Quadtree *qt, double cx, double cy, double half, int32_t initial_cap) {
    qt->node_cap = initial_cap > 16 ? initial_cap : 16;
    qt->nodes = (QtNode *)glorp_malloc((size_t)qt->node_cap * sizeof(QtNode));
    qt->node_count = 0;
    qt->total_points = 0;
    qt->splits = 0;
    qt->root = alloc_node(qt, cx, cy, half);
}

static inline int quadrant_of(const QtNode *n, double x, double y) {
    int east = (x >= n->cx) ? 1 : 0;
    int south = (y < n->cy) ? 2 : 0;
    return east | south; /* NW=0, NE=1, SW=2, SE=3 */
}

static bool insert_at(Quadtree *qt, int32_t node_idx, QtPoint pt, int depth) {
    QtNode *n = &qt->nodes[node_idx];
    double h = n->half;
    if (pt.x < n->cx - h || pt.x > n->cx + h || pt.y < n->cy - h || pt.y > n->cy + h) {
        return false;
    }

    if (n->count >= 0) {
        if (n->count < QT_CAP) {
            n->pts[n->count++] = pt;
            qt->total_points++;
            return true;
        }
        if (depth >= QT_MAX_DEPTH) {
            if (n->overflow_len >= n->overflow_cap) {
                int32_t nc = n->overflow_cap ? n->overflow_cap * 2 : 8;
                QtPoint *buf = (QtPoint *)glorp_realloc(n->overflow, (size_t)nc * sizeof(QtPoint));
                if (!buf) return false;
                n->overflow = buf;
                n->overflow_cap = nc;
            }
            n->overflow[n->overflow_len++] = pt;
            qt->total_points++;
            return true;
        }

        /* Split leaf into 4 quadrants */
        double qh = h * 0.5;
        double cx = n->cx;
        double cy = n->cy;
        QtPoint saved[QT_CAP];
        for (int i = 0; i < QT_CAP; i++) saved[i] = n->pts[i];
        n->count = -1;
        qt->splits++;

        int32_t c0 = alloc_node(qt, cx - qh, cy + qh, qh);
        int32_t c1 = alloc_node(qt, cx + qh, cy + qh, qh);
        int32_t c2 = alloc_node(qt, cx - qh, cy - qh, qh);
        int32_t c3 = alloc_node(qt, cx + qh, cy - qh, qh);
        if (c0 < 0 || c1 < 0 || c2 < 0 || c3 < 0) return false;

        /* Re-fetch pointer after potential realloc */
        n = &qt->nodes[node_idx];
        n->child[0] = c0;
        n->child[1] = c1;
        n->child[2] = c2;
        n->child[3] = c3;

        /* Re-insert existing 4 points (temporarily adjust total_points) */
        qt->total_points -= QT_CAP;
        for (int i = 0; i < QT_CAP; i++) {
            int q = quadrant_of(&qt->nodes[node_idx], saved[i].x, saved[i].y);
            insert_at(qt, qt->nodes[node_idx].child[q], saved[i], depth + 1);
        }
    }

    int q = quadrant_of(&qt->nodes[node_idx], pt.x, pt.y);
    return insert_at(qt, qt->nodes[node_idx].child[q], pt, depth + 1);
}

bool qt_insert(Quadtree *qt, QtPoint pt) {
    return insert_at(qt, qt->root, pt, 0);
}

static bool remove_at(Quadtree *qt, int32_t node_idx, uint32_t id, double x, double y) {
    QtNode *n = &qt->nodes[node_idx];
    double h = n->half;
    if (x < n->cx - h || x > n->cx + h || y < n->cy - h || y > n->cy + h) {
        return false;
    }
    if (n->count >= 0) {
        for (int32_t i = 0; i < n->count; i++) {
            if (n->pts[i].id == id) {
                n->pts[i] = n->pts[--n->count];
                qt->total_points--;
                return true;
            }
        }
        for (int32_t i = 0; i < n->overflow_len; i++) {
            if (n->overflow[i].id == id) {
                n->overflow[i] = n->overflow[--n->overflow_len];
                qt->total_points--;
                return true;
            }
        }
        return false;
    }
    int q = quadrant_of(n, x, y);
    if (!remove_at(qt, n->child[q], id, x, y)) {
        return false;
    }
    /* Collapse children back into leaf if total points <= QT_CAP */
    int32_t sum = 0;
    for (int i = 0; i < 4; i++) {
        const QtNode *ch = &qt->nodes[n->child[i]];
        if (ch->count < 0 || ch->overflow_len > 0) return true;
        sum += ch->count;
    }
    if (sum <= QT_CAP) {
        int32_t k = 0;
        for (int i = 0; i < 4; i++) {
            const QtNode *ch = &qt->nodes[n->child[i]];
            for (int32_t j = 0; j < ch->count; j++) {
                n->pts[k++] = ch->pts[j];
            }
            n->child[i] = -1;
        }
        n->count = k;
    }
    return true;
}

bool qt_remove(Quadtree *qt, uint32_t id, double x, double y) {
    return remove_at(qt, qt->root, id, x, y);
}

static void query_aabb_rec(const Quadtree *qt, int32_t node_idx,
                           double xmin, double ymin, double xmax, double ymax,
                           uint32_t *out_ids, int32_t max_out, int32_t *out_len,
                           uint32_t *visited) {
    const QtNode *n = &qt->nodes[node_idx];
    (*visited)++;
    if (n->cx + n->half < xmin || n->cx - n->half > xmax ||
        n->cy + n->half < ymin || n->cy - n->half > ymax) {
        return;
    }
    if (n->count >= 0) {
        for (int32_t i = 0; i < n->count; i++) {
            const QtPoint *p = &n->pts[i];
            if (p->x >= xmin && p->x <= xmax && p->y >= ymin && p->y <= ymax) {
                if (*out_len < max_out) out_ids[*out_len] = p->id;
                (*out_len)++;
            }
        }
        for (int32_t i = 0; i < n->overflow_len; i++) {
            const QtPoint *p = &n->overflow[i];
            if (p->x >= xmin && p->x <= xmax && p->y >= ymin && p->y <= ymax) {
                if (*out_len < max_out) out_ids[*out_len] = p->id;
                (*out_len)++;
            }
        }
        return;
    }
    for (int i = 0; i < 4; i++) {
        query_aabb_rec(qt, n->child[i], xmin, ymin, xmax, ymax,
                       out_ids, max_out, out_len, visited);
    }
}

int32_t qt_query_aabb(const Quadtree *qt, double xmin, double ymin, double xmax, double ymax,
                      uint32_t *out_ids, int32_t max_out, uint32_t *nodes_visited) {
    int32_t len = 0;
    *nodes_visited = 0;
    query_aabb_rec(qt, qt->root, xmin, ymin, xmax, ymax, out_ids, max_out, &len, nodes_visited);
    return len;
}

static void query_circle_rec(const Quadtree *qt, int32_t node_idx,
                             double qx, double qy, double r2,
                             uint32_t *out_ids, int32_t max_out, int32_t *out_len,
                             uint32_t *visited) {
    const QtNode *n = &qt->nodes[node_idx];
    (*visited)++;
    double dx = qx - n->cx;
    if (dx < 0) dx = -dx;
    double dy = qy - n->cy;
    if (dy < 0) dy = -dy;
    double ex = dx > n->half ? (dx - n->half) : 0.0;
    double ey = dy > n->half ? (dy - n->half) : 0.0;
    if (ex * ex + ey * ey > r2) {
        return;
    }
    if (n->count >= 0) {
        for (int32_t i = 0; i < n->count; i++) {
            const QtPoint *p = &n->pts[i];
            double pdx = p->x - qx;
            double pdy = p->y - qy;
            if (pdx * pdx + pdy * pdy <= r2) {
                if (*out_len < max_out) out_ids[*out_len] = p->id;
                (*out_len)++;
            }
        }
        for (int32_t i = 0; i < n->overflow_len; i++) {
            const QtPoint *p = &n->overflow[i];
            double pdx = p->x - qx;
            double pdy = p->y - qy;
            if (pdx * pdx + pdy * pdy <= r2) {
                if (*out_len < max_out) out_ids[*out_len] = p->id;
                (*out_len)++;
            }
        }
        return;
    }
    for (int i = 0; i < 4; i++) {
        query_circle_rec(qt, n->child[i], qx, qy, r2,
                         out_ids, max_out, out_len, visited);
    }
}

int32_t qt_query_circle(const Quadtree *qt, double qx, double qy, double radius,
                        uint32_t *out_ids, int32_t max_out, uint32_t *nodes_visited) {
    int32_t len = 0;
    *nodes_visited = 0;
    query_circle_rec(qt, qt->root, qx, qy, radius * radius, out_ids, max_out, &len, nodes_visited);
    return len;
}
