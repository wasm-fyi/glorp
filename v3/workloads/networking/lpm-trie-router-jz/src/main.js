// Longest-prefix-match (LPM) binary trie IPv4 routing table and packet lookup engine.
const MAX_NODES = 12000;
const N_ROUTES = 512;
const N_PACKETS = 4096;

const leftChild = new Int32Array(MAX_NODES);
const rightChild = new Int32Array(MAX_NODES);
const nextHop = new Int32Array(MAX_NODES);

let nodeCount = 0;

function allocNode() {
  const id = nodeCount++;
  leftChild[id] = -1;
  rightChild[id] = -1;
  nextHop[id] = -1;
  return id;
}

function insertRoute(prefix, plen, hop) {
  let cur = 0;
  for (let b = 0; b < plen; b++) {
    const bit = (prefix >>> (31 - b)) & 1;
    if (bit === 0) {
      if (leftChild[cur] < 0) leftChild[cur] = allocNode();
      cur = leftChild[cur];
    } else {
      if (rightChild[cur] < 0) rightChild[cur] = allocNode();
      cur = rightChild[cur];
    }
  }
  nextHop[cur] = hop;
}

function lookupIp(ip) {
  let cur = 0;
  let bestHop = nextHop[0];
  for (let b = 0; b < 32; b++) {
    const bit = (ip >>> (31 - b)) & 1;
    const nxt = bit === 0 ? leftChild[cur] : rightChild[cur];
    if (nxt < 0) break;
    cur = nxt;
    if (nextHop[cur] >= 0) bestHop = nextHop[cur];
  }
  return bestHop;
}

function __workloadChecksum() {
  nodeCount = 0;
  allocNode();
  nextHop[0] = 0; // Default route 0.0.0.0/0 -> gateway 0

  // Insert 512 deterministic IPv4 prefixes (/8 through /28)
  let rng = 0x8a5cd789 >>> 0;
  for (let i = 0; i < N_ROUTES; i++) {
    rng = (Math.imul(rng, 1664525) + 1013904223) >>> 0;
    const prefix = rng >>> 0;
    const plen = 8 + (i % 21); // 8..28
    const hop = 1 + (i % 63);
    insertRoute(prefix, plen, hop);
  }
  // Insert several overlapping high-traffic /8, /16, /24 enterprise subnets
  insertRoute(0x0a000000 >>> 0, 8, 101);
  insertRoute(0x0a140000 >>> 0, 16, 102);
  insertRoute(0x0a142a00 >>> 0, 24, 103);
  insertRoute(0xc0a80000 >>> 0, 16, 104);
  insertRoute(0xc0a80100 >>> 0, 24, 105);
  insertRoute(0xac100000 >>> 0, 12, 106);

  // Route 4096 synthetic destination IPv4 packets
  let hash = 2166136261 >>> 0;
  let defaultHits = 0;
  let specificHits = 0;
  let prng = 0x19283746 >>> 0;

  for (let p = 0; p < N_PACKETS; p++) {
    prng = (Math.imul(prng, 1664525) + 1013904223) >>> 0;
    let ip = prng >>> 0;
    const bucket = p & 7;
    if (bucket === 0) ip = (0x0a142a00 | (prng & 0xff)) >>> 0;
    else if (bucket === 1) ip = (0x0a140000 | (prng & 0xffff)) >>> 0;
    else if (bucket === 2) ip = (0xc0a80100 | (prng & 0xff)) >>> 0;
    else if (bucket === 3) ip = (0xac100000 | (prng & 0x0fffff)) >>> 0;

    const hop = lookupIp(ip);
    if (hop === 0) defaultHits++;
    else specificHits++;
    hash = Math.imul(hash ^ hop, 16777619) >>> 0;
  }

  hash = Math.imul(hash ^ nodeCount, 16777619) >>> 0;
  hash = Math.imul(hash ^ defaultHits, 16777619) >>> 0;
  hash = Math.imul(hash ^ specificHits, 16777619) >>> 0;
  return hash >>> 0;
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
