#include <stdint.h>
#include "glorp_shim.h"
#include "wren.h"

static const char policy[] = {
#embed "policy.wren"
    , 0
};

__attribute__((export_name("benchmark")))
uint32_t benchmark(void) {
    glorp_heap_reset();
    WrenConfiguration config;
    wrenInitConfiguration(&config);
    WrenVM *vm = wrenNewVM(&config);
    if (!vm || wrenInterpret(vm, "audit", policy) != WREN_RESULT_SUCCESS)
        __builtin_trap();
    wrenEnsureSlots(vm, 1);
    wrenGetVariable(vm, "audit", "Audit", 0);
    WrenHandle *run = wrenMakeCallHandle(vm, "run()");
    if (wrenCall(vm, run) != WREN_RESULT_SUCCESS || wrenGetSlotType(vm, 0) != WREN_TYPE_NUM)
        __builtin_trap();
    uint32_t result = (uint32_t)wrenGetSlotDouble(vm, 0);
    wrenReleaseHandle(vm, run);
    wrenFreeVM(vm);
    return result;
}
