///|
/// Pure, idempotent Wasm 3.0 GC benchmark entry point.
/// Parses Mermaid `flowchart TD/LR` DSL inputs with quoted labels,
/// multi-node fan-out edges, and nested subgraphs into typed WasmGC
/// graph models, then computes structural & cycle invariants.
pub fn benchmark() -> UInt64 {
  let corpus = build_mermaid_corpus()
  let mut acc = 14695981039346656037UL

  for round = 0; round < 30; round = round + 1 {
    for i = 0; i < corpus.length(); i = i + 1 {
      let fc = parse_mermaid_flowchart(corpus[i])
      let dg = analyze_flowchart(fc)
      acc = mix64(acc, dg.hash ^ round.to_uint64())
      acc = mix64(acc, dg.node_count.to_uint64())
      acc = mix64(acc, dg.edge_count.to_uint64())
      acc = mix64(acc, dg.subgraph_count.to_uint64())
      acc = mix64(acc, dg.roots.to_uint64())
      acc = mix64(acc, dg.sinks.to_uint64())
      acc = mix64(acc, dg.max_sg_depth.to_uint64())
      acc = mix64(acc, dg.back_edges.to_uint64())
    }
  }
  acc
}
