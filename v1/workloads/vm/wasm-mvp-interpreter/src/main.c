#include "wasm_vm.h"

uint64_t run_wasm_suite(void);

uint64_t benchmark(void) {
    glorp_heap_reset();
    return run_wasm_suite();
}
