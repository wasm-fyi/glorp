const nodes = new Int32Array(158);
const nextNodes = new Int32Array(156);
const totalW = new Int32Array(156);
const nbIdx = new Int32Array(156 * 5);
const nbW = new Int32Array(156 * 5);

function __workloadChecksum() {
  let digest = 17;
  for (let board = 0; board < 53; board++) {
    for (let node = 0; node < 156; node++) {
      const y = (node / 13) | 0;
      const x = node - y * 13;
      const h = 1 + ((node * 7 + board) % 3);
      const v = 1 + ((node * 17 + board * 13) % 3);
      const c = 15 + ((board * 19 + node * 5) % 21);
      const base = node * 5;
      nbIdx[base] = node;
      nbW[base] = c;
      nbIdx[base + 1] = x > 0 ? node - 1 : 156;
      nbW[base + 1] = h;
      nbIdx[base + 2] = x < 12 ? node + 1 : 157;
      nbW[base + 2] = h;
      nbIdx[base + 3] = y > 0 ? node - 13 : node;
      nbW[base + 3] = v;
      nbIdx[base + 4] = y < 11 ? node + 13 : node;
      nbW[base + 4] = v;
      totalW[node] = c + h + h + v + v;
    }
    nodes.fill(0);
    for (let tick = 0; tick < 152; tick++) {
      nodes[156] = tick % 41 < 26 ? 950 + board * 17 : 140 + board * 3;
      nodes[157] = 0;
      for (let node = 0; node < 156; node++) {
        const base = node * 5;
        const sum =
          nodes[nbIdx[base]] * nbW[base] +
          nodes[nbIdx[base + 1]] * nbW[base + 1] +
          nodes[nbIdx[base + 2]] * nbW[base + 2] +
          nodes[nbIdx[base + 3]] * nbW[base + 3] +
          nodes[nbIdx[base + 4]] * nbW[base + 4];
        nextNodes[node] = (sum / totalW[node]) | 0;
      }
      for (let node = 0; node < 156; node++) {
        nodes[node] = nextNodes[node];
      }
      if (tick % 7 === 0) {
        const reading = nodes[36] + nodes[75] * 2 + nodes[91] * 3 + nodes[142] * 5;
        digest = (digest * 31 + 17 * reading + tick) % 16777213;
      }
    }
  }
  return digest >>> 0;
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
