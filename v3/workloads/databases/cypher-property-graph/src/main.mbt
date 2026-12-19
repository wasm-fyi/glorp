// ============================================================================
// Exported Benchmark Entrypoint: OpenCypher Property Graph Engine on WasmGC
// ============================================================================

pub fn benchmark() -> UInt64 {
  run_cypher_workload()
}
