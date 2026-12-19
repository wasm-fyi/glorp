#include "tensor_vm.hpp"

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    tinyml_vm::TensorVM vm;
    vm.init();
    return tinyml_vm::run_tinyml_workloads(vm);
}
