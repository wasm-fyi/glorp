fn mix64(h : Int64, v : Int64) -> Int64 {
  let x = (h ^ v) * 0x100000001B3L
  x ^ ((x.reinterpret_as_uint64() >> 29).reinterpret_as_int64())
}

pub fn benchmark() -> Int64 {
  let vm = CadrMachine::new()
  let eval_sum = run_cadr_workload(vm)

  // Verify CADR architectural invariants ran
  if vm.cdr_next_hops < 500 ||
    vm.cdr_nil_hits < 20 ||
    vm.cdr_normal_hops == 0 ||
    vm.baker_evacuations == 0 ||
    vm.baker_barriers < 500 ||
    vm.traps_caught < 5 ||
    vm.micro_ops < 1000L {
    abort("CADR invariant violated")
  }

  let mut h = 0xCBF29CE484222325L
  h = mix64(h, eval_sum)
  h = mix64(h, vm.micro_ops)
  h = mix64(h, vm.cdr_next_hops.to_int64())
  h = mix64(h, vm.cdr_nil_hits.to_int64())
  h = mix64(h, vm.cdr_normal_hops.to_int64())
  h = mix64(h, vm.baker_evacuations.to_int64())
  h = mix64(h, vm.baker_barriers.to_int64())
  h = mix64(h, vm.traps_caught.to_int64())
  for i = 0; i < 16; i = i + 1 {
    h = mix64(h, vm.a_mem[i])
  }
  h
}
