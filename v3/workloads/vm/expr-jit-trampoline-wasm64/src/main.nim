import bytecode
import programs

var gVm: TrampolineVM

proc fnvMix(h_in: uint64, v: uint64): uint64 =
  var h = h_in
  h = h xor v
  h = h * 1099511628211'u64
  h = h xor (h shr 33)
  return h

# Custom Nim-side dynamic funcref handler patched at runtime (tests Nim -> C funcref table interop)
proc customNimHook(vm: ptr TrampolineVM, ins: ptr BcInstr) {.cdecl.} =
  vm.hook_events += 3
  if ins.op == OP_MUL_I:
    vm.hook_events += 1

proc benchmark*(): uint64 {.exportc: "benchmark".} =
  var h: uint64 = 14695981039346656037'u64

  # Phase 1: Horner + OP_F2I_SAT under Fast Mode vs Profile Mode vs Fused Mode
  buildHornerSatProgram(addr gVm)
  vm_init_fast_table(addr gVm)
  let rFast1 = vm_execute(addr gVm)

  buildHornerSatProgram(addr gVm)
  vm_init_fast_table(addr gVm)
  vm_patch_profiling_table(addr gVm)
  let rProf1 = vm_execute(addr gVm)
  if rFast1 != rProf1: return 0xDEAD0001'u64
  if gVm.sat_clamps == 0 or gVm.branches_taken == 0: return 0xDEAD0002'u64
  h = fnvMix(h, cast[uint64](rProf1))
  h = fnvMix(h, gVm.sat_clamps)
  h = fnvMix(h, gVm.branches_taken)

  buildHornerSatProgram(addr gVm)
  vm_init_fast_table(addr gVm)
  vm_patch_profiling_table(addr gVm)
  let fused1 = vm_fuse_superinstructions(addr gVm)
  let rFused1 = vm_execute(addr gVm)
  if rFused1 != rFast1 or fused1 == 0: return 0xDEAD0003'u64
  h = fnvMix(h, uint64(fused1))
  h = fnvMix(h, gVm.op_hist[OP_SUPER_INC_LT])

  # Phase 2: Recursive Fib + Bubble Sort under Fast vs Profile + Custom Nim Hook vs Fused
  buildFibSortProgram(addr gVm)
  vm_init_fast_table(addr gVm)
  let rFast2 = vm_execute(addr gVm)

  buildFibSortProgram(addr gVm)
  vm_init_fast_table(addr gVm)
  vm_patch_profiling_table(addr gVm)
  vm_set_hook(addr gVm, customNimHook)
  let rProf2 = vm_execute(addr gVm)
  if rFast2 != rProf2: return 0xDEAD0004'u64
  h = fnvMix(h, cast[uint64](rProf2))
  h = fnvMix(h, gVm.hook_events)
  h = fnvMix(h, gVm.op_hist[OP_CALL])
  h = fnvMix(h, gVm.op_hist[OP_MUL_I])

  buildFibSortProgram(addr gVm)
  vm_init_fast_table(addr gVm)
  let fused2 = vm_fuse_superinstructions(addr gVm)
  let rFused2 = vm_execute(addr gVm)
  if rFused2 != rFast2 or fused2 == 0: return 0xDEAD0005'u64
  h = fnvMix(h, uint64(fused2))
  h = fnvMix(h, gVm.steps)

  return h
