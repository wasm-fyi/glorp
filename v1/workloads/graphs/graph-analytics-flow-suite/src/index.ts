// Integrated Network Flow & Graph Analytics Suite
// Unites 6 full graph engines in one pure, zero-import, idempotent Wasm 1.0 MVP module:
//   1. Dinic's Max-Flow + Min-Cut Theorem Verification
//   2. Highest-Label Preflow-Push (HLPP) Max-Flow with Gap & Global Relabeling
//   3. Brandes' Exact Betweenness Centrality (Unweighted BFS + Weighted Dijkstra)
//   4. Multi-Level Louvain Modularity Optimization Clustering
//   5. Edmonds' Blossom Maximum Cardinality Matching (General Non-Bipartite Graphs)
//   6. Heavy-Light Decomposition (HLD) + Lazy-Propagation Segment Tree

import { arenaReset, FNV_OFFSET } from "./arena";
import { runFlowStage } from "./flow";
import { runBrandesStage } from "./brandes";
import { runLouvainStage } from "./louvain";
import { runBlossomStage } from "./blossom";
import { runHLDStage } from "./hld";

export function benchmark(): u64 {
  arenaReset();
  let digest: u64 = FNV_OFFSET;

  digest = runFlowStage(digest);
  if ((digest & 0xFFFF0000) == 0xDEAD0000) return digest;

  digest = runBrandesStage(digest);
  if ((digest & 0xFFFF0000) == 0xDEAD0000) return digest;

  digest = runLouvainStage(digest);
  if ((digest & 0xFFFF0000) == 0xDEAD0000) return digest;

  digest = runBlossomStage(digest);
  if ((digest & 0xFFFF0000) == 0xDEAD0000) return digest;

  digest = runHLDStage(digest);
  return digest;
}
