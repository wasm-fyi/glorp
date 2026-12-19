fn mix64(h : Int64, v : Int64) -> Int64 {
  let x = (h ^ v) * 0x100000001B3L
  x ^ ((x.reinterpret_as_uint64() >> 29).reinterpret_as_int64())
}

pub fn benchmark() -> Int64 {
  let img = build_smalltalk_image()
  let vm = img.vm
  let driver_cls = img.cls_driver
  let driver_obj = driver_cls.new_instance()
  vm.objects_allocated = vm.objects_allocated + 1

  let run_meth = driver_cls.methods.get("runAll").unwrap()

  let mut st_result = 0L
  try {
    match vm.exec_method(driver_obj, run_meth, driver_cls, []) {
      SmallInt(v) => st_result = v
      _ => abort("BenchmarkDriver>>runAll did not return SmallInteger")
    }
  } catch {
    NonLocalReturn(_, _) => abort("uncaught Smalltalk NonLocalReturn")
  }

  // Runtime invariants proving real Smalltalk-80 VM, PICs, closures, non-local returns, and DNU ran!
  if vm.pic.mono_hits == 0 ||
    vm.pic.poly_hits == 0 ||
    vm.pic.mega_hits == 0 ||
    vm.pic.cache_misses == 0 ||
    vm.pic.dnu_count == 0 ||
    vm.closures_invoked == 0 ||
    vm.non_local_returns == 0 ||
    vm.super_sends_count == 0 ||
    vm.objects_allocated == 0 {
    abort("Smalltalk VM workload invariant violated")
  }

  let mut h = st_result
  h = mix64(h, vm.instr_count)
  h = mix64(h, vm.sends_count)
  h = mix64(h, vm.super_sends_count.to_int64())
  h = mix64(h, vm.closures_created.to_int64())
  h = mix64(h, vm.closures_invoked.to_int64())
  h = mix64(h, vm.non_local_returns.to_int64())
  h = mix64(h, vm.objects_allocated.to_int64())
  h = mix64(h, vm.primitives_executed)
  h = mix64(h, vm.pic.mono_hits.to_int64())
  h = mix64(h, vm.pic.poly_hits.to_int64())
  h = mix64(h, vm.pic.mega_hits.to_int64())
  h = mix64(h, vm.pic.cache_misses.to_int64())
  h = mix64(h, vm.pic.dnu_count.to_int64())
  h
}
