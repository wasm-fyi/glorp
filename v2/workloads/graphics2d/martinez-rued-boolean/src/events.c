#include "sweep.h"
#include "glorp_shim.h"

#define MR_EPS 1e-9

static inline double d_abs(double v) { return v < 0.0 ? -v : v; }

bool mr_pt_eq(MrPoint a, MrPoint b) {
    return d_abs(a.x - b.x) <= MR_EPS && d_abs(a.y - b.y) <= MR_EPS;
}

int mr_pt_cmp(MrPoint a, MrPoint b) {
    if (d_abs(a.x - b.x) > MR_EPS) return (a.x < b.x) ? -1 : 1;
    if (d_abs(a.y - b.y) > MR_EPS) return (a.y < b.y) ? -1 : 1;
    return 0;
}

double mr_orient(MrPoint a, MrPoint b, MrPoint c) {
    return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
}

bool event_less(const SweepEvent *a, const SweepEvent *b) {
    int pc = mr_pt_cmp(a->p, b->p);
    if (pc != 0) return pc < 0;
    /* Same point: right endpoint comes before left endpoint */
    if (a->left != b->left) return !a->left;
    /* Both left or both right: compare slopes */
    double area = mr_orient(a->p, a->other->p, b->other->p);
    if (d_abs(area) > 1e-11) return area > 0.0;
    if (a->poly != b->poly) return a->poly < b->poly;
    return a->id < b->id;
}

static double seg_y_at_x(MrPoint p, MrPoint q, double x) {
    double dx = q.x - p.x;
    if (d_abs(dx) <= MR_EPS) return p.y;
    return p.y + (x - p.x) * (q.y - p.y) / dx;
}

int mr_seg_cmp(const SweepEvent *le1, const SweepEvent *le2) {
    if (le1 == le2) return 0;
    MrPoint p1 = le1->p;
    MrPoint q1 = le1->other->p;
    MrPoint p2 = le2->p;
    MrPoint q2 = le2->other->p;

    if (mr_pt_eq(p1, p2) && mr_pt_eq(q1, q2)) {
        return 0;
    }

    bool v1 = d_abs(q1.x - p1.x) <= MR_EPS;
    bool v2 = d_abs(q2.x - p2.x) <= MR_EPS;

    if (v1 && v2) {
        if (d_abs(p1.y - p2.y) > MR_EPS) return (p1.y < p2.y) ? -1 : 1;
        if (d_abs(q1.y - q2.y) > MR_EPS) return (q1.y < q2.y) ? -1 : 1;
        return (le1->id < le2->id) ? -1 : 1;
    }

    double x_eval = (p1.x > p2.x) ? p1.x : p2.x;
    double y1 = v1 ? p1.y : seg_y_at_x(p1, q1, x_eval);
    double y2 = v2 ? p2.y : seg_y_at_x(p2, q2, x_eval);

    if (v1 && !v2) {
        /* Vertical le1 spans [p1.y, q1.y] at p1.x; compare y2 against p1.y */
        if (d_abs(y2 - p1.y) > MR_EPS) return (p1.y < y2) ? -1 : 1;
        /* Both start at same point: non-vertical has finite slope < +inf */
        return 1;
    }
    if (!v1 && v2) {
        if (d_abs(y1 - p2.y) > MR_EPS) return (y1 < p2.y) ? -1 : 1;
        return -1;
    }

    if (d_abs(y1 - y2) > 1e-8) return (y1 < y2) ? -1 : 1;

    /* Equal y at x_eval: compare slopes (dx > 0 for both non-vertical) */
    double s1 = (q1.y - p1.y) / (q1.x - p1.x);
    double s2 = (q2.y - p2.y) / (q2.x - p2.x);
    if (d_abs(s1 - s2) > 1e-9) return (s1 < s2) ? -1 : 1;
    if (le1->poly != le2->poly) return (le1->poly < le2->poly) ? -1 : 1;
    return (le1->id < le2->id) ? -1 : 1;
}

void heap_init(EventHeap *h, uint32_t initial_cap) {
    h->cap = initial_cap < 64u ? 64u : initial_cap;
    h->size = 0;
    h->data = (SweepEvent **)glorp_malloc(sizeof(SweepEvent *) * h->cap);
}

void heap_push(EventHeap *h, SweepEvent *ev) {
    if (h->size >= h->cap) {
        uint32_t ncap = h->cap * 2u;
        SweepEvent **nd = (SweepEvent **)glorp_malloc(sizeof(SweepEvent *) * ncap);
        for (uint32_t i = 0; i < h->size; i++) nd[i] = h->data[i];
        h->data = nd;
        h->cap = ncap;
    }
    uint32_t idx = h->size++;
    while (idx > 0) {
        uint32_t p = (idx - 1u) >> 1;
        if (event_less(ev, h->data[p])) {
            h->data[idx] = h->data[p];
            idx = p;
        } else {
            break;
        }
    }
    h->data[idx] = ev;
}

SweepEvent *heap_pop(EventHeap *h) {
    if (h->size == 0) return NULL;
    SweepEvent *top = h->data[0];
    SweepEvent *last = h->data[--h->size];
    if (h->size > 0) {
        uint32_t idx = 0;
        for (;;) {
            uint32_t l = (idx << 1) + 1u;
            uint32_t r = l + 1u;
            if (l >= h->size) break;
            uint32_t best = l;
            if (r < h->size && event_less(h->data[r], h->data[l])) {
                best = r;
            }
            if (event_less(h->data[best], last)) {
                h->data[idx] = h->data[best];
                idx = best;
            } else {
                break;
            }
        }
        h->data[idx] = last;
    }
    return top;
}

/* --- Red-Black Tree Implementation --- */
#define RB_BLACK 0
#define RB_RED   1

void rbt_init(StatusRBTree *t, int32_t cap) {
    t->cap = cap < 64 ? 64 : cap;
    t->count = 0;
    t->root = -1;
    t->nodes = (RBNode *)glorp_malloc(sizeof(RBNode) * (size_t)t->cap);
}

static void rbt_rotate_left(StatusRBTree *t, int32_t x) {
    int32_t y = t->nodes[x].right;
    t->nodes[x].right = t->nodes[y].left;
    if (t->nodes[y].left != -1) {
        t->nodes[t->nodes[y].left].parent = x;
    }
    t->nodes[y].parent = t->nodes[x].parent;
    if (t->nodes[x].parent == -1) {
        t->root = y;
    } else if (x == t->nodes[t->nodes[x].parent].left) {
        t->nodes[t->nodes[x].parent].left = y;
    } else {
        t->nodes[t->nodes[x].parent].right = y;
    }
    t->nodes[y].left = x;
    t->nodes[x].parent = y;
}

static void rbt_rotate_right(StatusRBTree *t, int32_t y) {
    int32_t x = t->nodes[y].left;
    t->nodes[y].left = t->nodes[x].right;
    if (t->nodes[x].right != -1) {
        t->nodes[t->nodes[x].right].parent = y;
    }
    t->nodes[x].parent = t->nodes[y].parent;
    if (t->nodes[y].parent == -1) {
        t->root = x;
    } else if (y == t->nodes[t->nodes[y].parent].right) {
        t->nodes[t->nodes[y].parent].right = x;
    } else {
        t->nodes[t->nodes[y].parent].left = x;
    }
    t->nodes[x].right = y;
    t->nodes[y].parent = x;
}

int32_t rbt_insert(StatusRBTree *t, SweepEvent *ev) {
    if (t->count >= t->cap) {
        int32_t ncap = t->cap * 2;
        RBNode *nn = (RBNode *)glorp_malloc(sizeof(RBNode) * (size_t)ncap);
        for (int32_t i = 0; i < t->count; i++) nn[i] = t->nodes[i];
        t->nodes = nn;
        t->cap = ncap;
    }
    int32_t new_node = t->count++;
    int32_t z = new_node;
    t->nodes[z].ev = ev;
    t->nodes[z].left = -1;
    t->nodes[z].right = -1;
    t->nodes[z].parent = -1;
    t->nodes[z].color = RB_RED;
    ev->status_node = z;

    int32_t y = -1;
    int32_t x = t->root;
    while (x != -1) {
        y = x;
        if (mr_seg_cmp(ev, t->nodes[x].ev) < 0) {
            x = t->nodes[x].left;
        } else {
            x = t->nodes[x].right;
        }
    }
    t->nodes[z].parent = y;
    if (y == -1) {
        t->root = z;
    } else if (mr_seg_cmp(ev, t->nodes[y].ev) < 0) {
        t->nodes[y].left = z;
    } else {
        t->nodes[y].right = z;
    }

    /* RB insert fixup */
    while (z != t->root && t->nodes[t->nodes[z].parent].color == RB_RED) {
        int32_t p = t->nodes[z].parent;
        int32_t gp = t->nodes[p].parent;
        if (p == t->nodes[gp].left) {
            int32_t u = t->nodes[gp].right;
            if (u != -1 && t->nodes[u].color == RB_RED) {
                t->nodes[p].color = RB_BLACK;
                t->nodes[u].color = RB_BLACK;
                t->nodes[gp].color = RB_RED;
                z = gp;
            } else {
                if (z == t->nodes[p].right) {
                    z = p;
                    rbt_rotate_left(t, z);
                    p = t->nodes[z].parent;
                    gp = t->nodes[p].parent;
                }
                t->nodes[p].color = RB_BLACK;
                t->nodes[gp].color = RB_RED;
                rbt_rotate_right(t, gp);
            }
        } else {
            int32_t u = t->nodes[gp].left;
            if (u != -1 && t->nodes[u].color == RB_RED) {
                t->nodes[p].color = RB_BLACK;
                t->nodes[u].color = RB_BLACK;
                t->nodes[gp].color = RB_RED;
                z = gp;
            } else {
                if (z == t->nodes[p].left) {
                    z = p;
                    rbt_rotate_right(t, z);
                    p = t->nodes[z].parent;
                    gp = t->nodes[p].parent;
                }
                t->nodes[p].color = RB_BLACK;
                t->nodes[gp].color = RB_RED;
                rbt_rotate_left(t, gp);
            }
        }
    }
    t->nodes[t->root].color = RB_BLACK;
    return new_node;
}

static void rbt_transplant(StatusRBTree *t, int32_t u, int32_t v) {
    if (t->nodes[u].parent == -1) {
        t->root = v;
    } else if (u == t->nodes[t->nodes[u].parent].left) {
        t->nodes[t->nodes[u].parent].left = v;
    } else {
        t->nodes[t->nodes[u].parent].right = v;
    }
    if (v != -1) {
        t->nodes[v].parent = t->nodes[u].parent;
    }
}

static int32_t rbt_min(const StatusRBTree *t, int32_t x) {
    while (x != -1 && t->nodes[x].left != -1) x = t->nodes[x].left;
    return x;
}

static int32_t rbt_max(const StatusRBTree *t, int32_t x) {
    while (x != -1 && t->nodes[x].right != -1) x = t->nodes[x].right;
    return x;
}

int32_t rbt_next(const StatusRBTree *t, int32_t x) {
    if (x == -1) return -1;
    if (t->nodes[x].right != -1) return rbt_min(t, t->nodes[x].right);
    int32_t y = t->nodes[x].parent;
    while (y != -1 && x == t->nodes[y].right) {
        x = y;
        y = t->nodes[y].parent;
    }
    return y;
}

int32_t rbt_prev(const StatusRBTree *t, int32_t x) {
    if (x == -1) return -1;
    if (t->nodes[x].left != -1) return rbt_max(t, t->nodes[x].left);
    int32_t y = t->nodes[x].parent;
    while (y != -1 && x == t->nodes[y].left) {
        x = y;
        y = t->nodes[y].parent;
    }
    return y;
}

void rbt_remove(StatusRBTree *t, int32_t z) {
    if (z == -1) return;
    t->nodes[z].ev->status_node = -1;

    int32_t y = z;
    uint8_t y_orig_color = t->nodes[y].color;
    int32_t x = -1;
    int32_t x_parent = -1;

    if (t->nodes[z].left == -1) {
        x = t->nodes[z].right;
        x_parent = t->nodes[z].parent;
        rbt_transplant(t, z, t->nodes[z].right);
    } else if (t->nodes[z].right == -1) {
        x = t->nodes[z].left;
        x_parent = t->nodes[z].parent;
        rbt_transplant(t, z, t->nodes[z].left);
    } else {
        y = rbt_min(t, t->nodes[z].right);
        y_orig_color = t->nodes[y].color;
        x = t->nodes[y].right;
        if (t->nodes[y].parent == z) {
            x_parent = y;
            if (x != -1) t->nodes[x].parent = y;
        } else {
            x_parent = t->nodes[y].parent;
            rbt_transplant(t, y, t->nodes[y].right);
            t->nodes[y].right = t->nodes[z].right;
            t->nodes[t->nodes[y].right].parent = y;
        }
        rbt_transplant(t, z, y);
        t->nodes[y].left = t->nodes[z].left;
        t->nodes[t->nodes[y].left].parent = y;
        t->nodes[y].color = t->nodes[z].color;
    }

    if (y_orig_color == RB_BLACK) {
        while (x != t->root && (x == -1 || t->nodes[x].color == RB_BLACK)) {
            if (x_parent == -1) break;
            if (x == t->nodes[x_parent].left) {
                int32_t w = t->nodes[x_parent].right;
                if (w != -1 && t->nodes[w].color == RB_RED) {
                    t->nodes[w].color = RB_BLACK;
                    t->nodes[x_parent].color = RB_RED;
                    rbt_rotate_left(t, x_parent);
                    w = t->nodes[x_parent].right;
                }
                if (w == -1) {
                    x = x_parent;
                    x_parent = t->nodes[x].parent;
                    continue;
                }
                bool wl_blk = (t->nodes[w].left == -1 || t->nodes[t->nodes[w].left].color == RB_BLACK);
                bool wr_blk = (t->nodes[w].right == -1 || t->nodes[t->nodes[w].right].color == RB_BLACK);
                if (wl_blk && wr_blk) {
                    t->nodes[w].color = RB_RED;
                    x = x_parent;
                    x_parent = t->nodes[x].parent;
                } else {
                    if (wr_blk) {
                        if (t->nodes[w].left != -1) t->nodes[t->nodes[w].left].color = RB_BLACK;
                        t->nodes[w].color = RB_RED;
                        rbt_rotate_right(t, w);
                        w = t->nodes[x_parent].right;
                    }
                    t->nodes[w].color = t->nodes[x_parent].color;
                    t->nodes[x_parent].color = RB_BLACK;
                    if (t->nodes[w].right != -1) t->nodes[t->nodes[w].right].color = RB_BLACK;
                    rbt_rotate_left(t, x_parent);
                    x = t->root;
                    break;
                }
            } else {
                int32_t w = t->nodes[x_parent].left;
                if (w != -1 && t->nodes[w].color == RB_RED) {
                    t->nodes[w].color = RB_BLACK;
                    t->nodes[x_parent].color = RB_RED;
                    rbt_rotate_right(t, x_parent);
                    w = t->nodes[x_parent].left;
                }
                if (w == -1) {
                    x = x_parent;
                    x_parent = t->nodes[x].parent;
                    continue;
                }
                bool wl_blk = (t->nodes[w].left == -1 || t->nodes[t->nodes[w].left].color == RB_BLACK);
                bool wr_blk = (t->nodes[w].right == -1 || t->nodes[t->nodes[w].right].color == RB_BLACK);
                if (wl_blk && wr_blk) {
                    t->nodes[w].color = RB_RED;
                    x = x_parent;
                    x_parent = t->nodes[x].parent;
                } else {
                    if (wl_blk) {
                        if (t->nodes[w].right != -1) t->nodes[t->nodes[w].right].color = RB_BLACK;
                        t->nodes[w].color = RB_RED;
                        rbt_rotate_left(t, w);
                        w = t->nodes[x_parent].left;
                    }
                    t->nodes[w].color = t->nodes[x_parent].color;
                    t->nodes[x_parent].color = RB_BLACK;
                    if (t->nodes[w].left != -1) t->nodes[t->nodes[w].left].color = RB_BLACK;
                    rbt_rotate_right(t, x_parent);
                    x = t->root;
                    break;
                }
            }
        }
        if (x != -1) t->nodes[x].color = RB_BLACK;
    }
}
