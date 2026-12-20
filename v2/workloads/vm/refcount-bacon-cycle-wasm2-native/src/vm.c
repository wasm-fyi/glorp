#include "bacon_gc.h"

#define REG_COUNT 16

typedef struct {
    GcObj *regs[REG_COUNT];
} VmState;

static void vm_set_reg(GcHeap *h, VmState *vm, int r, GcObj *obj) {
    gc_inc_ref(obj);
    GcObj *old = vm->regs[r];
    vm->regs[r] = obj;
    gc_dec_ref(h, old);
}

static void vm_clear_regs(GcHeap *h, VmState *vm) {
    for (int i = 0; i < REG_COUNT; i++) {
        if (vm->regs[i]) {
            gc_dec_ref(h, vm->regs[i]);
            vm->regs[i] = NULL;
        }
    }
}

static uint64_t sum_graph(GcObj *o, uint32_t depth) {
    if (!o || depth == 0) return 0;
    uint64_t acc = (uint64_t)o->val ^ ((uint64_t)o->id * 2654435761ULL);
    for (uint16_t i = 0; i < o->nslots; i++) {
        if (o->slots[i]) {
            acc = acc * 1315423911ULL + sum_graph(o->slots[i], depth - 1);
        }
    }
    return acc;
}

/* Build a doubly-linked ring of n nodes with cross-chords */
static GcObj *make_ring(GcHeap *h, int n, int64_t seed) {
    GcObj *head = gc_alloc(h, 3, seed);
    GcObj *prev = head;
    for (int i = 1; i < n; i++) {
        GcObj *node = gc_alloc(h, 3, seed + i * 17);
        gc_set_slot(h, prev, 0, node);
        gc_set_slot(h, node, 1, prev);
        if (i >= 2) {
            gc_set_slot(h, node, 2, head);
        }
        gc_dec_ref(h, prev == head ? NULL : prev);
        prev = node;
    }
    gc_set_slot(h, prev, 0, head);
    gc_set_slot(h, head, 1, prev);
    if (prev != head) {
        gc_dec_ref(h, prev);
    }
    return head;
}

uint64_t run_vm_workloads(GcHeap *h, int *ok_out) {
    uint64_t chk = glorp_fnv1a64_init();
    VmState vm;
    for (int i = 0; i < REG_COUNT; i++) vm.regs[i] = NULL;

    /* 1. Create and drop cyclic rings repeatedly; verify cycles get reclaimed */
    for (int round = 0; round < 32; round++) {
        int len = 3 + (round % 9);
        GcObj *ring = make_ring(h, len, round * 100 + 7);
        vm_set_reg(h, &vm, round & 3, ring);
        gc_dec_ref(h, ring);
        chk = glorp_fnv1a64_u64(chk, sum_graph(vm.regs[round & 3], 4));

        if ((round & 3) == 3) {
            /* Overwrite reg 0 with a self-cycle, then drop it */
            GcObj *self = gc_alloc(h, 2, round * 13);
            gc_set_slot(h, self, 0, self);
            vm_set_reg(h, &vm, 0, self);
            gc_dec_ref(h, self);
            gc_collect_cycles(h);
        }
    }
    chk = glorp_fnv1a64_u64(chk, h->live_objs);

    /* 2. Mutual cycles sharing an external live DAG node (tests scan_black rescue!) */
    GcObj *shared_leaf = gc_alloc(h, 1, 99991);
    vm_set_reg(h, &vm, 15, shared_leaf);
    gc_dec_ref(h, shared_leaf);

    for (int iter = 0; iter < 40; iter++) {
        GcObj *a = gc_alloc(h, 2, iter * 11 + 1);
        GcObj *b = gc_alloc(h, 2, iter * 11 + 2);
        GcObj *c = gc_alloc(h, 2, iter * 11 + 3);
        gc_set_slot(h, a, 0, b);
        gc_set_slot(h, b, 0, c);
        gc_set_slot(h, c, 0, a);
        /* Point into shared_leaf which is also rooted in reg 15 */
        gc_set_slot(h, b, 1, vm.regs[15]);
        gc_set_slot(h, c, 1, vm.regs[15]);

        /* Temporarily root in reg 4, mutate, then drop */
        vm_set_reg(h, &vm, 4, a);
        gc_dec_ref(h, a);
        gc_dec_ref(h, b);
        gc_dec_ref(h, c);
        chk = glorp_fnv1a64_u64(chk, sum_graph(vm.regs[4], 3));
        vm_set_reg(h, &vm, 4, NULL);

        if ((iter % 5) == 4) {
            gc_collect_cycles(h);
        }
    }

    /* shared_leaf MUST still be alive and untouched! */
    if (vm.regs[15]->val != 99991 || vm.regs[15]->rc < 1) {
        *ok_out = 0;
        return 0;
    }

    /* 3. Tree of interconnected cycles (closure-env simulation) */
    for (int k = 0; k < 24; k++) {
        GcObj *env0 = gc_alloc(h, 3, k * 1000);
        GcObj *env1 = gc_alloc(h, 3, k * 1000 + 1);
        GcObj *fn0  = gc_alloc(h, 2, k * 1000 + 2);
        GcObj *fn1  = gc_alloc(h, 2, k * 1000 + 3);
        gc_set_slot(h, env0, 0, fn0);
        gc_set_slot(h, env0, 1, env1);
        gc_set_slot(h, env1, 0, fn1);
        gc_set_slot(h, env1, 1, env0);
        gc_set_slot(h, fn0, 0, env0);
        gc_set_slot(h, fn0, 1, fn1);
        gc_set_slot(h, fn1, 0, env1);

        vm_set_reg(h, &vm, 5 + (k % 5), env0);
        gc_dec_ref(h, env0);
        gc_dec_ref(h, env1);
        gc_dec_ref(h, fn0);
        gc_dec_ref(h, fn1);
        chk = glorp_fnv1a64_u64(chk, sum_graph(vm.regs[5 + (k % 5)], 3));
        if ((k % 6) == 5) gc_collect_cycles(h);
    }

    /* Drop all VM root registers and run final cycle collection */
    vm_clear_regs(h, &vm);
    gc_collect_cycles(h);

    /* Verify exact memory conservation: zero live objects remain */
    if (h->live_objs != 0 || h->total_allocs != (h->total_freed_rc + h->total_freed_cycle)) {
        *ok_out = 0;
        return 0;
    }

    chk = glorp_fnv1a64_u64(chk, h->total_allocs);
    chk = glorp_fnv1a64_u64(chk, h->total_freed_rc);
    chk = glorp_fnv1a64_u64(chk, h->total_freed_cycle);
    chk = glorp_fnv1a64_u64(chk, h->cycle_collections);
    chk = glorp_fnv1a64_u64(chk, h->gray_marks);
    chk = glorp_fnv1a64_u64(chk, h->black_rescues);

    *ok_out = 1;
    return chk;
}
