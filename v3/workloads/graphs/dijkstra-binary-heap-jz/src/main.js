// Multi-source Dijkstra shortest paths with a flat binary min-heap on a CSR weighted graph.
const N_VERTS = 256;
const DEG = 6;
const N_EDGES = N_VERTS * DEG;
const INF = 0x3fffffff;

const head = new Int32Array(N_VERTS + 1);
const edgeTo = new Int32Array(N_EDGES);
const edgeW = new Int32Array(N_EDGES);
const dist = new Int32Array(N_VERTS);
const heapV = new Int32Array(N_EDGES + N_VERTS);
const heapD = new Int32Array(N_EDGES + N_VERTS);

function buildGraph() {
  let rng = 0x7f4a7c15 >>> 0;
  let e = 0;
  for (let u = 0; u < N_VERTS; u++) {
    head[u] = e;
    // Guarantee ring connectivity + 5 deterministic random outgoing edges
    edgeTo[e] = (u + 1) & (N_VERTS - 1);
    edgeW[e] = 5 + ((u * 13) & 31);
    e++;
    for (let k = 1; k < DEG; k++) {
      rng = (Math.imul(rng, 1664525) + 1013904223) >>> 0;
      let v = (rng >>> 24) & (N_VERTS - 1);
      if (v === u) v = (u + k * 7) & (N_VERTS - 1);
      const w = 1 + ((rng >>> 12) & 255);
      edgeTo[e] = v;
      edgeW[e] = w;
      e++;
    }
  }
  head[N_VERTS] = e;
}

function runDijkstra(src) {
  for (let i = 0; i < N_VERTS; i++) dist[i] = INF;
  dist[src] = 0;

  let hSize = 0;
  heapV[0] = src;
  heapD[0] = 0;
  hSize = 1;

  while (hSize > 0) {
    const u = heapV[0];
    const d = heapD[0];
    hSize--;
    if (hSize > 0) {
      const lv = heapV[hSize];
      const ld = heapD[hSize];
      let i = 0;
      while (true) {
        let l = (i << 1) + 1;
        if (l >= hSize) break;
        let r = l + 1;
        let smallest = l;
        if (r < hSize && heapD[r] < heapD[l]) smallest = r;
        if (ld <= heapD[smallest]) break;
        heapV[i] = heapV[smallest];
        heapD[i] = heapD[smallest];
        i = smallest;
      }
      heapV[i] = lv;
      heapD[i] = ld;
    }

    if (d > dist[u]) continue;

    const eEnd = head[u + 1];
    for (let e = head[u]; e < eEnd; e++) {
      const v = edgeTo[e];
      const nd = d + edgeW[e];
      if (nd < dist[v]) {
        dist[v] = nd;
        let idx = hSize++;
        while (idx > 0) {
          const parent = (idx - 1) >> 1;
          if (heapD[parent] <= nd) break;
          heapV[idx] = heapV[parent];
          heapD[idx] = heapD[parent];
          idx = parent;
        }
        heapV[idx] = v;
        heapD[idx] = nd;
      }
    }
  }

  let acc = 0;
  for (let i = 0; i < N_VERTS; i++) {
    acc = (Math.imul(acc ^ dist[i], 16777619) + i) >>> 0;
  }
  return acc >>> 0;
}

function __workloadChecksum() {
  buildGraph();
  let hash = 2166136261 >>> 0;
  for (let s = 0; s < 16; s++) {
    const res = runDijkstra((s * 17) & (N_VERTS - 1));
    hash = Math.imul(hash ^ (res & 0xffff), 16777619) >>> 0;
    hash = Math.imul(hash ^ ((res >>> 16) & 0xffff), 16777619) >>> 0;
  }
  return hash >>> 0;
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
