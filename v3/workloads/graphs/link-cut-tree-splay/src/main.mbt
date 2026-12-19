// Exported Benchmark Entrypoint: Sleator-Tarjan Link-Cut Tree Dynamic Paths

pub fn benchmark() -> UInt64 {
  let mut h : UInt64 = 0xcbf29ce484222325UL
  h = mix64(h, run_verified_dynamic_forest(0x4c43545f56455231UL))
  h = mix64(h, run_dynamic_mst_maintenance(0x4c43545f4d535432UL))
  h = mix64(h, run_large_forest_stress(0x4c43545f53545233UL))
  h
}
