///|
/// Bryant ROBDD ITE Apply Engine Benchmark Entry Point.

pub fn benchmark() -> UInt64 {
  let h_fta = run_fault_tree_suite()
  let h_add = run_adder_equivalence()

  let q4 = run_nqueens_bdd(4)
  if q4 != 2 {
    panic()
  }
  let q5 = run_nqueens_bdd(5)
  if q5 != 10 {
    panic()
  }

  let mut h : UInt64 = 0xBDD1_7E00_0000_0001UL
  h = (h * 1099511628211UL) ^ h_fta
  h = (h * 1099511628211UL) ^ h_add
  h = (h * 1099511628211UL) ^ q4.to_uint64()
  h = (h * 1099511628211UL) ^ q5.to_uint64()
  h
}
