module main;

import gc_heap;
import graph_mutator;

gc_heap::GcHeap g_heap;

fn ulong benchmark() @export("benchmark") {
    return graph_mutator::run_workload(&g_heap);
}
