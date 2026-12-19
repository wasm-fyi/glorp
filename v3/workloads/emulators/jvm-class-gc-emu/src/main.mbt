fn mix64(h : Int64, v : Int64) -> Int64 {
  let x = (h ^ v) * 0x100000001B3L
  x ^ ((x.reinterpret_as_uint64() >> 29).reinterpret_as_int64())
}

pub fn benchmark() -> Int64 {
  let raw_classes = emit_all_benchmark_classes()
  let linker = JvmLinker::new()
  for i = 0; i < raw_classes.length(); i = i + 1 {
    let _ = linker.define_class(raw_classes[i])
  }
  linker.link_all()

  let vm = JvmVm::new(linker)
  let driver_cls = linker.classes.get("bench/Driver").unwrap()
  let run_meth = driver_cls.declared_methods.get("runAll:()J").unwrap()

  let mut result = 0L
  try {
    vm.ensure_clinit(driver_cls)
    match vm.exec_method(driver_cls, run_meth, []) {
      Some(VLong(v)) => result = v
      _ => abort("Driver.runAll did not return long")
    }
  } catch {
    JvmThrow(_) => abort("uncaught JVM exception")
  }

  // Runtime invariants proving real virtual, interface, and exception unwinding ran!
  if vm.virtual_calls == 0 ||
    vm.interface_calls == 0 ||
    vm.exceptions_caught == 0 ||
    vm.objects_allocated == 0 ||
    vm.checkcasts == 0 ||
    vm.instanceofs == 0 {
    abort("JVM workload invariant violated")
  }

  let mut h = result
  h = mix64(h, vm.instr_count)
  h = mix64(h, vm.virtual_calls.to_int64())
  h = mix64(h, vm.interface_calls.to_int64())
  h = mix64(h, vm.exceptions_caught.to_int64())
  h = mix64(h, vm.objects_allocated.to_int64())
  h = mix64(h, linker.linked_cp_entries.to_int64())
  h = mix64(h, linker.total_vtable_slots.to_int64())
  h = mix64(h, linker.total_itable_slots.to_int64())
  h
}
