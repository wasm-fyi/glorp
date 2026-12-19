import {
  resetJoinPlan,
  addRelationAtom,
  runTriejoin,
  getMatchCount,
  getMatchChecksum
} from "./leapfrog";
import { relL0Len, getLevelKey, getChildStart, getChildEnd } from "./trie";
import { buildSkewedGraph, buildMixedHypergraph } from "./graph_gen";

@inline
function fnv1a64(h: u64, v: u64): u64 {
  let x = h ^ v;
  x *= 1099511628211;
  return x;
}

// Reference brute-force triangle counter on small graph for exact equivalence check
function bruteForceTriangles(relId: i32, numVerts: u32): u64 {
  const n = relL0Len(relId);
  // Build dense u32 adjacency bitmatrix in a small static buffer (numVerts <= 64)
  const adjPtr = memory.data(64 * 8); // 64 x u64
  memory.fill(adjPtr, 0, 64 * 8);

  for (let i: i32 = 0; i < n; i++) {
    const u = getLevelKey(relId, 0, i);
    if (u >= numVerts) continue;
    const s = getChildStart(relId, 0, i);
    const e = getChildEnd(relId, 0, i);
    let mask = load<u64>(adjPtr + ((<usize>u) << 3));
    for (let p = s; p < e; p++) {
      const v = getLevelKey(relId, 1, p);
      if (v < numVerts) mask |= (<u64>1) << v;
    }
    store<u64>(adjPtr + ((<usize>u) << 3), mask);
  }

  let tris: u64 = 0;
  for (let a: u32 = 0; a < numVerts; a++) {
    const ma = load<u64>(adjPtr + ((<usize>a) << 3));
    for (let b = a + 1; b < numVerts; b++) {
      if (((ma >> b) & 1) == 0) continue;
      const mb = load<u64>(adjPtr + ((<usize>b) << 3));
      const common = ma & mb & ((~<u64>0) << (b + 1));
      tris += <u64>popcnt(common);
    }
  }
  return tris;
}

export function runAllJoinBenchmarks(): u64 {
  let h: u64 = 14695981039346656037;

  // 1. Small graph exactness cross-check (WCOJ vs Bitset Brute-Force)
  {
    const edgeRel = buildSkewedGraph(48, 8, 5, 4, 0x1111222233334444);
    resetJoinPlan(3);
    addRelationAtom(edgeRel, 0, 1, -1); // E(a, b)
    addRelationAtom(edgeRel, 1, 2, -1); // E(b, c)
    addRelationAtom(edgeRel, 0, 2, -1); // E(a, c)
    runTriejoin();
    const wcojTris = getMatchCount();
    const exactTris = bruteForceTriangles(edgeRel, 48);
    h = fnv1a64(h, wcojTris == exactTris ? 1 : 0);
    h = fnv1a64(h, wcojTris);
    h = fnv1a64(h, getMatchChecksum());
  }

  // 2. Large skewed graph: Triangle, 4-Clique (K4), and 4-Cycle+Chord (Diamond)
  {
    const edgeRel = buildSkewedGraph(512, 36, 7, 8, 0x9E3779B97F4A7C15);

    // Query A: Cyclic Triangle E(a,b) /\ E(b,c) /\ E(a,c)
    resetJoinPlan(3);
    addRelationAtom(edgeRel, 0, 1, -1);
    addRelationAtom(edgeRel, 1, 2, -1);
    addRelationAtom(edgeRel, 0, 2, -1);
    runTriejoin();
    h = fnv1a64(h, getMatchCount());
    h = fnv1a64(h, getMatchChecksum());

    // Query B: 4-Clique K4(a,b,c,d) = 6-way cyclic join
    resetJoinPlan(4);
    addRelationAtom(edgeRel, 0, 1, -1);
    addRelationAtom(edgeRel, 0, 2, -1);
    addRelationAtom(edgeRel, 0, 3, -1);
    addRelationAtom(edgeRel, 1, 2, -1);
    addRelationAtom(edgeRel, 1, 3, -1);
    addRelationAtom(edgeRel, 2, 3, -1);
    runTriejoin();
    h = fnv1a64(h, getMatchCount());
    h = fnv1a64(h, getMatchChecksum());

    // Query C: Diamond (4-cycle + chord) E(a,b) /\ E(a,c) /\ E(b,d) /\ E(c,d) /\ E(b,c)
    resetJoinPlan(4);
    addRelationAtom(edgeRel, 0, 1, -1);
    addRelationAtom(edgeRel, 0, 2, -1);
    addRelationAtom(edgeRel, 1, 2, -1);
    addRelationAtom(edgeRel, 1, 3, -1);
    addRelationAtom(edgeRel, 2, 3, -1);
    runTriejoin();
    h = fnv1a64(h, getMatchCount());
    h = fnv1a64(h, getMatchChecksum());
  }

  // 3. Mixed-arity cyclic join: Fact(a, b, c) /\ Edge(a, b) /\ Edge(b, c) /\ Hot(c)
  {
    const rels = buildMixedHypergraph(160, 0xCAFEBABE12345678);
    resetJoinPlan(3);
    addRelationAtom(rels[0], 0, 1, 2); // Fact(a, b, c)
    addRelationAtom(rels[1], 0, 1, -1); // Edge(a, b)
    addRelationAtom(rels[1], 1, 2, -1); // Edge(b, c)
    addRelationAtom(rels[2], 2, -1, -1); // Hot(c)
    runTriejoin();
    h = fnv1a64(h, getMatchCount());
    h = fnv1a64(h, getMatchChecksum());
  }

  return h;
}
