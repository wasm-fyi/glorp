// ChaCha20 20-round stream cipher + keyed 32-bit block MAC over 4096 bytes.
const N_BLOCKS = 64;
const DATA_LEN = N_BLOCKS * 64;

const state = new Uint32Array(16);
const work = new Uint32Array(16);
const key = new Uint32Array(8);
const nonce = new Uint32Array(3);
const buf = new Uint8Array(DATA_LEN);

function rotl32(v, n) {
  return ((v << n) | (v >>> (32 - n))) >>> 0;
}

function quarterRound(a, b, c, d) {
  let wa = work[a];
  let wb = work[b];
  let wc = work[c];
  let wd = work[d];

  wa = (wa + wb) >>> 0; wd = rotl32(wd ^ wa, 16);
  wc = (wc + wd) >>> 0; wb = rotl32(wb ^ wc, 12);
  wa = (wa + wb) >>> 0; wd = rotl32(wd ^ wa, 8);
  wc = (wc + wd) >>> 0; wb = rotl32(wb ^ wc, 7);

  work[a] = wa;
  work[b] = wb;
  work[c] = wc;
  work[d] = wd;
}

function chacha20Block(counter) {
  // "expand 32-byte k"
  state[0] = 0x61707865;
  state[1] = 0x3320646e;
  state[2] = 0x79622d32;
  state[3] = 0x6b206574;
  for (let i = 0; i < 8; i++) state[4 + i] = key[i];
  state[12] = counter >>> 0;
  state[13] = nonce[0];
  state[14] = nonce[1];
  state[15] = nonce[2];

  for (let i = 0; i < 16; i++) work[i] = state[i];

  for (let r = 0; r < 10; r++) {
    // Column rounds
    quarterRound(0, 4, 8, 12);
    quarterRound(1, 5, 9, 13);
    quarterRound(2, 6, 10, 14);
    quarterRound(3, 7, 11, 15);
    // Diagonal rounds
    quarterRound(0, 5, 10, 15);
    quarterRound(1, 6, 11, 12);
    quarterRound(2, 7, 8, 13);
    quarterRound(3, 4, 9, 14);
  }

  for (let i = 0; i < 16; i++) {
    work[i] = (work[i] + state[i]) >>> 0;
  }
}

function __workloadChecksum() {
  for (let i = 0; i < 8; i++) {
    key[i] = (0x03020100 + Math.imul(i, 0x04040404)) >>> 0;
  }
  nonce[0] = 0x09000000;
  nonce[1] = 0x4a000000;
  nonce[2] = 0x00000000;

  // Deterministic plaintext
  for (let i = 0; i < DATA_LEN; i++) {
    buf[i] = ((i * 73 + (i >>> 3) * 19 + 41) & 255);
  }

  // Encrypt all 64 blocks with ChaCha20
  for (let blk = 0; blk < N_BLOCKS; blk++) {
    chacha20Block((blk + 1) >>> 0);
    const base = blk << 6;
    for (let w = 0; w < 16; w++) {
      const kw = work[w];
      const off = base + (w << 2);
      buf[off] ^= kw & 255;
      buf[off + 1] ^= (kw >>> 8) & 255;
      buf[off + 2] ^= (kw >>> 16) & 255;
      buf[off + 3] ^= (kw >>> 24) & 255;
    }
  }

  // Derive MAC key from block 0 and compute keyed ARX authentication tag
  chacha20Block(0);
  let h0 = work[0] ^ 0x6a09e667;
  let h1 = work[1] ^ 0xbb67ae85;
  let h2 = work[2] ^ 0x3c6ef372;
  let h3 = work[3] ^ 0xa54ff53a;

  for (let i = 0; i < DATA_LEN; i += 4) {
    const m = (buf[i] | (buf[i + 1] << 8) | (buf[i + 2] << 16) | (buf[i + 3] << 24)) >>> 0;
    h0 = (h0 + m) >>> 0;
    h1 = rotl32(h1 ^ h0, 13);
    h2 = (h2 + h1) >>> 0;
    h3 = rotl32(h3 ^ h2, 17);
    h0 = rotl32((h0 + h3) >>> 0, 7);
    h2 = (h2 ^ m) >>> 0;
  }

  return ((h0 ^ h1) + (h2 ^ h3)) >>> 0;
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
