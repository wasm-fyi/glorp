// Benchmark Entrypoint: Self-Contained Lexical Scheme/Lisp VM on WasmGC
//
// Instantiates a fresh Scheme VM per round, loads the R5RS prelude, executes
// all 8 real Scheme workloads (symbolic differentiation, N-Queens, merge/quick
// sort on Cons lists, 3000-hop TCO mutual recursion + CPS closures, memoized
// lazy prime sieve streams with `set!`, Cons BST, `guard`/`raise` exception
// recovery, and `define-macro` + quasiquote splicing), validates expected
// results, and hashes all outputs + VM metrics into a deterministic UInt64.

pub fn benchmark() -> UInt64 {
  let prelude = get_scheme_prelude()
  let suites = get_scheme_suites()
  let mut h : UInt64 = 0xcbf29ce484222325UL
  let telemetry = Buffer(capacity=256)

  for round = 0; round < 3; round = round + 1 {
    let vm = SchemeVm::new()
    let run_res : Result[UInt64, SchemeError] = try {
      ignore(vm.run_source(prelude))
      let mut rh = mix64(0x517cc1b727220a95UL, round.to_uint64())
      for i = 0; i < suites.length(); i = i + 1 {
        let suite = suites[i]
        let out = vm.run_source(suite.code)
        match suite.expected_int {
          Some(exp) =>
            match out {
              VFixnum(actual) =>
                if actual != exp {
                  abort("scheme suite expected value mismatch: " + suite.name)
                }
              _ => abort("scheme suite expected fixnum: " + suite.name)
            }
          None => ()
        }
        rh = mix64(rh, hash_sval(out, 0))
      }
      // Verify exception handling & TCO telemetry are genuinely exercised
      if vm.metrics.tail_calls < 5000 ||
        vm.metrics.exceptions_caught < 6 ||
        vm.metrics.macro_expansions < 5 {
        abort("scheme vm metrics below threshold")
      }
      rh = mix64(rh, vm.metrics.cons_allocs.to_uint64())
      rh = mix64(rh, vm.metrics.closure_allocs.to_uint64())
      rh = mix64(rh, vm.metrics.tail_calls.to_uint64())
      rh = mix64(rh, vm.metrics.env_lookups.to_uint64())
      rh = mix64(rh, vm.metrics.exceptions_caught.to_uint64())
      rh = mix64(rh, vm.metrics.macro_expansions.to_uint64())
      if round == 0 {
        telemetry.write_int_le(vm.metrics.cons_allocs)
        telemetry.write_int_le(vm.metrics.closure_allocs)
        telemetry.write_int_le(vm.metrics.tail_calls)
        telemetry.write_int_le(vm.metrics.exceptions_caught)
        telemetry.write_int_le(vm.metrics.macro_expansions)
      }
      Ok(rh)
    } catch {
      _err => Err(_err)
    }
    match run_res {
      Ok(rh) => h = mix64(h, rh)
      Err(_) => abort("unexpected uncaught SchemeError")
    }
  }

  let bytes = telemetry.to_bytes()
  for i = 0; i < bytes.length(); i = i + 1 {
    h = mix64(h, bytes[i].to_uint64())
  }
  h
}
