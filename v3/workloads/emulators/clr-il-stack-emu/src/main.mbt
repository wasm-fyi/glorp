/// Entry point for clr-il-stack-emu: runs negative verifier checks, verifies & executes
/// embedded .NET IL assemblies on WasmGC with Wasm 3.0 exception handling, enforces
/// runtime invariants, and returns a deterministic 64-bit checksum.

fn mix64(h : Int64, v : Int64) -> Int64 {
  let x = (h ^ v) * 0x100000001B3L
  x ^ ((x.reinterpret_as_uint64() >> 29).reinterpret_as_int64())
}

pub fn benchmark() -> Int64 {
  let meta = build_clr_metadata()

  // 1. Prove CIL static verifier rejects invalid IL (ref struct boxing, stack mismatch, bad rethrow)
  let bad_snippets = build_invalid_verifier_tests(meta)
  let bad_stats = VerifyStats::new()
  let mut rejected_count = 0
  for i = 0; i < bad_snippets.length(); i = i + 1 {
    match verify_method(meta, bad_snippets[i], bad_stats) {
      Ok(_) => abort("CIL verifier unexpectedly accepted invalid snippet: " + bad_snippets[i].key)
      Err(_) => rejected_count = rejected_count + 1
    }
  }
  if rejected_count != 3 {
    abort("CIL verifier negative test count mismatch")
  }

  // 2. Execute Bench.Driver.RunAll() on ClrVm (verifying every instantiated method on demand)
  let vm = ClrVm::new(meta)
  let entry = meta.resolve_method(mref(TClass("Bench.Driver", []), "RunAll"))
  let mut result = 0L
  try {
    match vm.exec_method(entry, []) {
      Some(VInt64(v)) => result = v
      _ => abort("Bench.Driver.RunAll did not return int64")
    }
  } catch {
    ClrThrow(_) => abort("uncaught CLR exception")
  }

  // 3. Check static ResourceTracker.ActiveHandles == 0 (proving all finally blocks balanced!)
  let res_inst = meta.instantiate_type(TClass("Bench.ResourceTracker", []))
  let ah_slot = res_inst.static_slot_map.get("ActiveHandles").unwrap()
  match res_inst.static_fields[ah_slot] {
    VInt32(n) => if n != 0 { abort("ResourceTracker ActiveHandles leak") }
    _ => abort("ActiveHandles type mismatch")
  }

  // 4. Strict runtime invariants
  if vm.verify_stats.verified_methods < 12 ||
    vm.verify_stats.verified_eh_clauses == 0 ||
    meta.generic_type_instantiations < 4 ||
    meta.generic_method_instantiations < 2 ||
    vm.boxes == 0 ||
    vm.unboxes == 0 ||
    vm.span_ops == 0 ||
    vm.span_slices == 0 ||
    vm.calls_virtual == 0 ||
    vm.calls_interface == 0 ||
    vm.exceptions_caught < 5 ||
    vm.finally_runs < 5 ||
    vm.rethrows == 0 {
    abort("CLR VM invariant violated")
  }

  let mut h = result
  h = mix64(h, rejected_count.to_int64())
  h = mix64(h, vm.instr_count)
  h = mix64(h, vm.verify_stats.verified_methods.to_int64())
  h = mix64(h, vm.verify_stats.verified_instructions.to_int64())
  h = mix64(h, vm.verify_stats.verified_branches.to_int64())
  h = mix64(h, vm.verify_stats.verified_eh_clauses.to_int64())
  h = mix64(h, meta.generic_type_instantiations.to_int64())
  h = mix64(h, meta.generic_method_instantiations.to_int64())
  h = mix64(h, vm.boxes.to_int64())
  h = mix64(h, vm.unboxes.to_int64())
  h = mix64(h, vm.span_ops.to_int64())
  h = mix64(h, vm.span_slices.to_int64())
  h = mix64(h, vm.calls_static.to_int64())
  h = mix64(h, vm.calls_virtual.to_int64())
  h = mix64(h, vm.calls_interface.to_int64())
  h = mix64(h, vm.exceptions_thrown.to_int64())
  h = mix64(h, vm.exceptions_caught.to_int64())
  h = mix64(h, vm.finally_runs.to_int64())
  h = mix64(h, vm.rethrows.to_int64())
  h = mix64(h, vm.objects_allocated.to_int64())
  h = mix64(h, vm.arrays_allocated.to_int64())
  h
}
