#include "vm.hpp"

static forth::ForthVM g_vm;

extern "C" __attribute__((export_name("benchmark")))
uint32_t benchmark() {
    g_vm.reset();
    int32_t main_xt = 0;
    forth::build_benchmark_program(g_vm, main_xt);
    return g_vm.run(main_xt);
}
