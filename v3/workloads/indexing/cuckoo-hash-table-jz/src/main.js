// Open-addressed cuckoo hash table with dual hash functions, eviction chains, and mixed CRUD.
const TABLE_CAP = 2048;
const TABLE_MASK = TABLE_CAP - 1;
const MAX_KICKS = 64;
const N_OPS = 1400;

const t1Key = new Uint32Array(TABLE_CAP);
const t1Val = new Uint32Array(TABLE_CAP);
const t1Occ = new Uint8Array(TABLE_CAP);
const t2Key = new Uint32Array(TABLE_CAP);
const t2Val = new Uint32Array(TABLE_CAP);
const t2Occ = new Uint8Array(TABLE_CAP);

function hash1(k) {
  let x = k >>> 0;
  x = Math.imul(x ^ (x >>> 16), 0x45d9f3b) >>> 0;
  x = Math.imul(x ^ (x >>> 16), 0x45d9f3b) >>> 0;
  return (x ^ (x >>> 16)) & TABLE_MASK;
}

function hash2(k) {
  let x = (k ^ 0x9e3779b9) >>> 0;
  x = Math.imul(x ^ (x >>> 15), 0x2c1b3c6d) >>> 0;
  x = Math.imul(x ^ (x >>> 12), 0x297a2d39) >>> 0;
  return (x ^ (x >>> 15)) & TABLE_MASK;
}

function cuckooLookup(k) {
  const i1 = hash1(k);
  if (t1Occ[i1] && t1Key[i1] === k) return t1Val[i1];
  const i2 = hash2(k);
  if (t2Occ[i2] && t2Key[i2] === k) return t2Val[i2];
  return 0xffffffff >>> 0;
}

function cuckooDelete(k) {
  const i1 = hash1(k);
  if (t1Occ[i1] && t1Key[i1] === k) {
    t1Occ[i1] = 0;
    return 1;
  }
  const i2 = hash2(k);
  if (t2Occ[i2] && t2Key[i2] === k) {
    t2Occ[i2] = 0;
    return 1;
  }
  return 0;
}

function cuckooInsert(k, v) {
  const i1 = hash1(k);
  if (t1Occ[i1] && t1Key[i1] === k) {
    t1Val[i1] = v;
    return 0;
  }
  const i2 = hash2(k);
  if (t2Occ[i2] && t2Key[i2] === k) {
    t2Val[i2] = v;
    return 0;
  }

  let curK = k >>> 0;
  let curV = v >>> 0;
  for (let kick = 0; kick < MAX_KICKS; kick++) {
    const p1 = hash1(curK);
    if (t1Occ[p1] === 0) {
      t1Occ[p1] = 1;
      t1Key[p1] = curK;
      t1Val[p1] = curV;
      return kick;
    }
    let tmpK = t1Key[p1];
    let tmpV = t1Val[p1];
    t1Key[p1] = curK;
    t1Val[p1] = curV;
    curK = tmpK;
    curV = tmpV;

    const p2 = hash2(curK);
    if (t2Occ[p2] === 0) {
      t2Occ[p2] = 1;
      t2Key[p2] = curK;
      t2Val[p2] = curV;
      return kick + 1;
    }
    tmpK = t2Key[p2];
    tmpV = t2Val[p2];
    t2Key[p2] = curK;
    t2Val[p2] = curV;
    curK = tmpK;
    curV = tmpV;
  }
  return -1;
}

function __workloadChecksum() {
  for (let i = 0; i < TABLE_CAP; i++) {
    t1Occ[i] = 0;
    t2Occ[i] = 0;
  }

  let totalKicks = 0;
  let failedInserts = 0;
  let hits = 0;
  let misses = 0;
  let deletes = 0;
  let valSum = 0;

  // Phase 1: insert 1400 deterministic keys
  for (let i = 0; i < N_OPS; i++) {
    const k = (Math.imul(i + 1, 2654435761) ^ 0x12345678) >>> 0;
    const v = (i * 17 + 3) >>> 0;
    const res = cuckooInsert(k, v);
    if (res < 0) failedInserts++;
    else totalKicks += res;
  }

  // Phase 2: delete every 4th key, then re-insert new keys
  for (let i = 0; i < N_OPS; i += 4) {
    const k = (Math.imul(i + 1, 2654435761) ^ 0x12345678) >>> 0;
    deletes += cuckooDelete(k);
  }
  for (let i = 0; i < 400; i++) {
    const k = (Math.imul(i + 5000, 2246822519) ^ 0x87654321) >>> 0;
    const res = cuckooInsert(k, (i * 29 + 11) >>> 0);
    if (res < 0) failedInserts++;
    else totalKicks += res;
  }

  // Phase 3: probe both present and absent keys
  for (let i = 0; i < N_OPS + 500; i++) {
    const k = (Math.imul(i + 1, 2654435761) ^ 0x12345678) >>> 0;
    const v = cuckooLookup(k);
    if (v === (0xffffffff >>> 0)) {
      misses++;
    } else {
      hits++;
      valSum = (valSum + v) >>> 0;
    }
  }

  let hash = 2166136261 >>> 0;
  hash = Math.imul(hash ^ totalKicks, 16777619) >>> 0;
  hash = Math.imul(hash ^ failedInserts, 16777619) >>> 0;
  hash = Math.imul(hash ^ hits, 16777619) >>> 0;
  hash = Math.imul(hash ^ misses, 16777619) >>> 0;
  hash = Math.imul(hash ^ deletes, 16777619) >>> 0;
  hash = Math.imul(hash ^ (valSum & 0xffff), 16777619) >>> 0;
  hash = Math.imul(hash ^ ((valSum >>> 16) & 0xffff), 16777619) >>> 0;
  return hash >>> 0;
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
