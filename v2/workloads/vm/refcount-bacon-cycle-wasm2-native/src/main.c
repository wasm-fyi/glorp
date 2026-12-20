#include "bacon_gc.h"

uint64_t benchmark(void) {
    glorp_heap_reset();
    GcHeap heap;
    gc_heap_init(&heap);

    int ok = 0;
    uint64_t chk = run_vm_workloads(&heap, &ok);
    if (!ok) {
        return 0xDEAD000300000001ULL ^ heap.live_objs;
    }
    return chk;
}
