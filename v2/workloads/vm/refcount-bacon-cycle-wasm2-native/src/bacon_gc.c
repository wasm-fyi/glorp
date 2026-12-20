#include "bacon_gc.h"

void gc_heap_init(GcHeap *h) {
    h->root_cap = 256;
    h->roots = (GcObj **)glorp_calloc(h->root_cap, sizeof(GcObj *));
    h->root_count = 0;
    h->next_id = 1;
    h->live_objs = 0;
    h->total_allocs = 0;
    h->total_freed_rc = 0;
    h->total_freed_cycle = 0;
    h->cycle_collections = 0;
    h->gray_marks = 0;
    h->black_rescues = 0;
}

static void free_obj(GcObj *o) {
    glorp_free(o);
}

GcObj *gc_alloc(GcHeap *h, uint16_t nslots, int64_t val) {
    size_t sz = sizeof(GcObj) + (size_t)nslots * sizeof(GcObj *);
    GcObj *o = (GcObj *)glorp_calloc(1, sz);
    o->rc = 1;
    o->id = h->next_id++;
    o->nslots = nslots;
    o->color = GC_BLACK;
    o->buffered = 0;
    o->val = val;
    h->live_objs++;
    h->total_allocs++;
    return o;
}

void gc_inc_ref(GcObj *o) {
    if (!o) return;
    o->rc++;
    o->color = GC_BLACK;
}

static void possible_root(GcHeap *h, GcObj *o) {
    if (o->color != GC_PURPLE) {
        o->color = GC_PURPLE;
        if (!o->buffered) {
            o->buffered = 1;
            if (h->root_count == h->root_cap) {
                h->root_cap *= 2;
                h->roots = (GcObj **)glorp_realloc(h->roots, h->root_cap * sizeof(GcObj *));
            }
            h->roots[h->root_count++] = o;
        }
    }
}

static void release(GcHeap *h, GcObj *o) {
    for (uint16_t i = 0; i < o->nslots; i++) {
        GcObj *child = o->slots[i];
        if (child) {
            o->slots[i] = NULL;
            gc_dec_ref(h, child);
        }
    }
    o->color = GC_BLACK;
    if (!o->buffered) {
        h->live_objs--;
        h->total_freed_rc++;
        free_obj(o);
    }
}

void gc_dec_ref(GcHeap *h, GcObj *o) {
    if (!o) return;
    o->rc--;
    if (o->rc == 0) {
        release(h, o);
    } else {
        possible_root(h, o);
    }
}

void gc_set_slot(GcHeap *h, GcObj *parent, uint16_t idx, GcObj *child) {
    if (!parent || idx >= parent->nslots) return;
    gc_inc_ref(child);
    GcObj *old = parent->slots[idx];
    parent->slots[idx] = child;
    gc_dec_ref(h, old);
}

static void mark_gray(GcHeap *h, GcObj *o) {
    if (o->color != GC_GRAY) {
        o->color = GC_GRAY;
        h->gray_marks++;
        for (uint16_t i = 0; i < o->nslots; i++) {
            GcObj *t = o->slots[i];
            if (t) {
                t->rc--;
                mark_gray(h, t);
            }
        }
    }
}

static void scan_black(GcHeap *h, GcObj *o) {
    o->color = GC_BLACK;
    h->black_rescues++;
    for (uint16_t i = 0; i < o->nslots; i++) {
        GcObj *t = o->slots[i];
        if (t) {
            t->rc++;
            if (t->color != GC_BLACK) {
                scan_black(h, t);
            }
        }
    }
}

static void scan(GcHeap *h, GcObj *o) {
    if (o->color == GC_GRAY) {
        if (o->rc > 0) {
            scan_black(h, o);
        } else {
            o->color = GC_WHITE;
            for (uint16_t i = 0; i < o->nslots; i++) {
                if (o->slots[i]) {
                    scan(h, o->slots[i]);
                }
            }
        }
    }
}

static void collect_white(GcHeap *h, GcObj *o) {
    if (o->color == GC_WHITE && !o->buffered) {
        o->color = GC_BLACK;
        for (uint16_t i = 0; i < o->nslots; i++) {
            GcObj *t = o->slots[i];
            if (t) {
                o->slots[i] = NULL;
                collect_white(h, t);
            }
        }
        h->live_objs--;
        h->total_freed_cycle++;
        free_obj(o);
    }
}

void gc_collect_cycles(GcHeap *h) {
    h->cycle_collections++;

    /* Phase 1: MarkRoots */
    size_t kept = 0;
    for (size_t i = 0; i < h->root_count; i++) {
        GcObj *s = h->roots[i];
        if (s->color == GC_PURPLE && s->rc > 0) {
            mark_gray(h, s);
            h->roots[kept++] = s;
        } else {
            s->buffered = 0;
            if (s->color == GC_BLACK && s->rc == 0) {
                h->live_objs--;
                h->total_freed_rc++;
                free_obj(s);
            }
        }
    }
    h->root_count = kept;

    /* Phase 2: ScanRoots */
    for (size_t i = 0; i < h->root_count; i++) {
        scan(h, h->roots[i]);
    }

    /* Phase 3: CollectRoots */
    for (size_t i = 0; i < h->root_count; i++) {
        GcObj *s = h->roots[i];
        s->buffered = 0;
        collect_white(h, s);
    }
    h->root_count = 0;
}
