// Exported Benchmark Entrypoint: Holm-de Lichtenberg-Thorup Dynamic Connectivity

pub fn benchmark() -> UInt64 {
  let mut h : UInt64 = 0xcbf29ce484222325UL
  h = mix64(h, run_adversarial_verified_scenario())
  h = mix64(h, run_community_bridge_cascade())
  h = mix64(h, run_grid_percolation_faults())
  h
}
