// Pure FIPS 180-4 SHA-256 using static linear-memory scratch buffers (zero heap allocation).

const SHA256_K_PTR: usize = memory.data<u32>([
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
]);

const SHA256_W_PTR: usize = memory.data(64 * 4);
const SHA256_STATE_PTR: usize = memory.data(8 * 4);
const SHA256_BLOCK_PTR: usize = memory.data(64);

@inline
function readBE32(ptr: usize): u32 {
  return (
    (<u32>load<u8>(ptr) << 24) |
    (<u32>load<u8>(ptr + 1) << 16) |
    (<u32>load<u8>(ptr + 2) << 8) |
    <u32>load<u8>(ptr + 3)
  );
}

@inline
function writeBE32(ptr: usize, v: u32): void {
  store<u8>(ptr, <u8>(v >>> 24));
  store<u8>(ptr + 1, <u8>(v >>> 16));
  store<u8>(ptr + 2, <u8>(v >>> 8));
  store<u8>(ptr + 3, <u8>v);
}

function sha256Compress(blockPtr: usize): void {
  for (let i: usize = 0; i < 16; i++) {
    store<u32>(SHA256_W_PTR + (i << 2), readBE32(blockPtr + (i << 2)));
  }
  for (let i: usize = 16; i < 64; i++) {
    const w15 = load<u32>(SHA256_W_PTR + ((i - 15) << 2));
    const w2 = load<u32>(SHA256_W_PTR + ((i - 2) << 2));
    const s0 = rotr<u32>(w15, 7) ^ rotr<u32>(w15, 18) ^ (w15 >>> 3);
    const s1 = rotr<u32>(w2, 17) ^ rotr<u32>(w2, 19) ^ (w2 >>> 10);
    const w16 = load<u32>(SHA256_W_PTR + ((i - 16) << 2));
    const w7 = load<u32>(SHA256_W_PTR + ((i - 7) << 2));
    store<u32>(SHA256_W_PTR + (i << 2), w16 + s0 + w7 + s1);
  }

  let a = load<u32>(SHA256_STATE_PTR + 0);
  let b = load<u32>(SHA256_STATE_PTR + 4);
  let c = load<u32>(SHA256_STATE_PTR + 8);
  let d = load<u32>(SHA256_STATE_PTR + 12);
  let e = load<u32>(SHA256_STATE_PTR + 16);
  let f = load<u32>(SHA256_STATE_PTR + 20);
  let g = load<u32>(SHA256_STATE_PTR + 24);
  let h = load<u32>(SHA256_STATE_PTR + 28);

  for (let i: usize = 0; i < 64; i++) {
    const S1 = rotr<u32>(e, 6) ^ rotr<u32>(e, 11) ^ rotr<u32>(e, 25);
    const ch = (e & f) ^ ((~e) & g);
    const temp1 = h + S1 + ch + load<u32>(SHA256_K_PTR + (i << 2)) + load<u32>(SHA256_W_PTR + (i << 2));
    const S0 = rotr<u32>(a, 2) ^ rotr<u32>(a, 13) ^ rotr<u32>(a, 22);
    const maj = (a & b) ^ (a & c) ^ (b & c);
    const temp2 = S0 + maj;

    h = g;
    g = f;
    f = e;
    e = d + temp1;
    d = c;
    c = b;
    b = a;
    a = temp1 + temp2;
  }

  store<u32>(SHA256_STATE_PTR + 0, load<u32>(SHA256_STATE_PTR + 0) + a);
  store<u32>(SHA256_STATE_PTR + 4, load<u32>(SHA256_STATE_PTR + 4) + b);
  store<u32>(SHA256_STATE_PTR + 8, load<u32>(SHA256_STATE_PTR + 8) + c);
  store<u32>(SHA256_STATE_PTR + 12, load<u32>(SHA256_STATE_PTR + 12) + d);
  store<u32>(SHA256_STATE_PTR + 16, load<u32>(SHA256_STATE_PTR + 16) + e);
  store<u32>(SHA256_STATE_PTR + 20, load<u32>(SHA256_STATE_PTR + 20) + f);
  store<u32>(SHA256_STATE_PTR + 24, load<u32>(SHA256_STATE_PTR + 24) + g);
  store<u32>(SHA256_STATE_PTR + 28, load<u32>(SHA256_STATE_PTR + 28) + h);
}

export function sha256(inPtr: usize, len: usize, outPtr: usize): void {
  store<u32>(SHA256_STATE_PTR + 0, 0x6a09e667);
  store<u32>(SHA256_STATE_PTR + 4, 0xbb67ae85);
  store<u32>(SHA256_STATE_PTR + 8, 0x3c6ef372);
  store<u32>(SHA256_STATE_PTR + 12, 0xa54ff53a);
  store<u32>(SHA256_STATE_PTR + 16, 0x510e527f);
  store<u32>(SHA256_STATE_PTR + 20, 0x9b05688c);
  store<u32>(SHA256_STATE_PTR + 24, 0x1f83d9ab);
  store<u32>(SHA256_STATE_PTR + 28, 0x5be0cd19);

  let off: usize = 0;
  while (len - off >= 64) {
    sha256Compress(inPtr + off);
    off += 64;
  }

  let rem = len - off;
  for (let i: usize = 0; i < rem; i++) {
    store<u8>(SHA256_BLOCK_PTR + i, load<u8>(inPtr + off + i));
  }
  store<u8>(SHA256_BLOCK_PTR + rem, 0x80);
  rem++;
  if (rem > 56) {
    for (let i: usize = rem; i < 64; i++) {
      store<u8>(SHA256_BLOCK_PTR + i, 0);
    }
    sha256Compress(SHA256_BLOCK_PTR);
    rem = 0;
  }
  for (let i: usize = rem; i < 56; i++) {
    store<u8>(SHA256_BLOCK_PTR + i, 0);
  }
  const bitLen: u64 = (<u64>len) << 3;
  writeBE32(SHA256_BLOCK_PTR + 56, <u32>(bitLen >>> 32));
  writeBE32(SHA256_BLOCK_PTR + 60, <u32>bitLen);
  sha256Compress(SHA256_BLOCK_PTR);

  for (let i: usize = 0; i < 8; i++) {
    writeBE32(outPtr + (i << 2), load<u32>(SHA256_STATE_PTR + (i << 2)));
  }
}
