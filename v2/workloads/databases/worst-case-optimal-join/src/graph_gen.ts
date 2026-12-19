import {
  beginStaging,
  pushStage1,
  pushStage2,
  pushStage3,
  commitStagedTrie,
  resetTrieArena
} from "./trie";

@inline
function splitmix64(state: u64): u64 {
  let z = state + 0x9e3779b97f4a7c15;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

// Directed oriented graph (u < v) on N vertices with dense clique communities + hub supernodes
// (classic worst-case adversarial input where binary joins blow up on 2-paths through hubs)
export function buildSkewedGraph(
  numVerts: u32,
  numCliques: u32,
  cliqueSize: u32,
  hubCount: u32,
  seed: u64
): i32 {
  resetTrieArena();
  beginStaging(2);

  let rng = seed;

  // 1. Dense local cliques (guarantees rich triangles and K4s)
  for (let c: u32 = 0; c < numCliques; c++) {
    const base = (c * (cliqueSize - 2)) % (numVerts - cliqueSize);
    for (let i: u32 = 0; i < cliqueSize; i++) {
      for (let j = i + 1; j < cliqueSize; j++) {
        const u = base + i;
        const v = base + j;
        pushStage2(u < v ? u : v, u < v ? v : u);
      }
    }
  }

  // 2. High-degree hub supernodes (connect hubs to ~40% of vertices)
  for (let h: u32 = 0; h < hubCount; h++) {
    const hubV = (h * 53 + 7) % numVerts;
    for (let v: u32 = 0; v < numVerts; v++) {
      if (v == hubV) continue;
      rng = splitmix64(rng);
      if ((rng & 3) == 0) {
        pushStage2(hubV < v ? hubV : v, hubV < v ? v : hubV);
      }
    }
  }

  // 3. Random background scale-free edges
  for (let e: u32 = 0; e < 2400; e++) {
    rng = splitmix64(rng);
    const u = <u32>(rng % <u64>numVerts);
    rng = splitmix64(rng);
    const v = <u32>(rng % <u64>numVerts);
    if (u != v) {
      pushStage2(u < v ? u : v, u < v ? v : u);
    }
  }

  return commitStagedTrie();
}

// Build ternary Fact(a, b, c) + binary Edge(a, b) + unary Hot(c) for mixed-arity WCOJ
export function buildMixedHypergraph(numVerts: u32, seed: u64): StaticArray<i32> {
  resetTrieArena();
  const rels = new StaticArray<i32>(3);
  let rng = seed;

  // Rel 0: Ternary Fact(a, b, c)
  beginStaging(3);
  for (let i: u32 = 0; i < 4000; i++) {
    rng = splitmix64(rng);
    const a = <u32>((rng & 0xFF) % numVerts);
    const b = <u32>(((rng >> 8) & 0xFF) % numVerts);
    const c = <u32>(((rng >> 16) & 0xFF) % numVerts);
    pushStage3(a, b, c);
  }
  // Inject structured cyclic tuples
  for (let k: u32 = 0; k + 3 < numVerts; k++) {
    pushStage3(k, k + 1, k + 2);
    pushStage3(k, k + 1, k + 3);
    pushStage3(k, k + 2, k + 3);
  }
  rels[0] = commitStagedTrie();

  // Rel 1: Binary Edge(u, v)
  beginStaging(2);
  for (let i: u32 = 0; i < 3000; i++) {
    rng = splitmix64(rng);
    const u = <u32>((rng & 0xFF) % numVerts);
    const v = <u32>(((rng >> 12) & 0xFF) % numVerts);
    if (u != v) pushStage2(u, v);
  }
  for (let k: u32 = 0; k + 3 < numVerts; k++) {
    pushStage2(k, k + 1);
    pushStage2(k + 1, k + 2);
    pushStage2(k + 1, k + 3);
    pushStage2(k + 2, k + 3);
  }
  rels[1] = commitStagedTrie();

  // Rel 2: Unary Hot(c)
  beginStaging(1);
  for (let c: u32 = 0; c < numVerts; c++) {
    if ((c % 3) != 1) {
      pushStage1(c);
    }
  }
  rels[2] = commitStagedTrie();

  return rels;
}
