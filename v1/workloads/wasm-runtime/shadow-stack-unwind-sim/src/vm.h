#ifndef VM_H
#define VM_H

#include "shadow_stack.h"

uint32_t verify_unwind_kats(ShadowRuntime *rt);
uint64_t run_deep_unwind_workload(ShadowRuntime *rt);

#endif
