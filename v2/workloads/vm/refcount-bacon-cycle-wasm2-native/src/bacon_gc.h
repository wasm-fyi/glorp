#ifndef BACON_GC_H
#define BACON_GC_H

#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"

typedef enum {
    GC_BLACK  = 0, /* In use or free */
    GC_GRAY   = 1, /* Possible member of cycle (trial-decremented) */
    GC_WHITE  = 2, /* Member of garbage cycle */
    GC_PURPLE = 3  /* Possible root of cycle */
} GcColor;

typedef struct GcObj {
    uint32_t rc;
    uint32_t id;
    uint16_t nslots;
    uint8_t  color;
    uint8_t  buffered;
    int64_t  val;
    struct GcObj *slots[];
} GcObj;

typedef struct {
    GcObj   **roots;
    size_t    root_count;
    size_t    root_cap;
    uint32_t  next_id;
    uint64_t  live_objs;
    uint64_t  total_allocs;
    uint64_t  total_freed_rc;
    uint64_t  total_freed_cycle;
    uint64_t  cycle_collections;
    uint64_t  gray_marks;
    uint64_t  black_rescues;
} GcHeap;

void gc_heap_init(GcHeap *h);
GcObj *gc_alloc(GcHeap *h, uint16_t nslots, int64_t val);
void gc_inc_ref(GcObj *o);
void gc_dec_ref(GcHeap *h, GcObj *o);
void gc_set_slot(GcHeap *h, GcObj *parent, uint16_t idx, GcObj *child);
void gc_collect_cycles(GcHeap *h);

uint64_t run_vm_workloads(GcHeap *h, int *ok_out);

#endif
