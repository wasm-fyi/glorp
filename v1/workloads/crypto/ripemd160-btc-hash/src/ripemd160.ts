// RIPEMD-160 dual-stream compression function with 80-step permutation LUTs.

const RMD_RL_PTR: usize = memory.data<u8>([
  0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
  7, 4, 13, 1, 10, 6, 15, 3, 12, 0, 9, 5, 2, 14, 11, 8,
  3, 10, 14, 4, 9, 15, 8, 1, 2, 7, 0, 6, 13, 11, 5, 12,
  1, 9, 11, 10, 0, 8, 12, 4, 13, 3, 7, 15, 14, 5, 6, 2,
  4, 0, 5, 9, 7, 12, 2, 10, 14, 1, 3, 8, 11, 6, 15, 13
]);

const RMD_RR_PTR: usize = memory.data<u8>([
  5, 14, 7, 0, 9, 2, 11, 4, 13, 6, 15, 8, 1, 10, 3, 12,
  6, 11, 3, 7, 0, 13, 5, 10, 14, 15, 8, 12, 4, 9, 1, 2,
  15, 5, 1, 3, 7, 14, 6, 9, 11, 8, 12, 2, 10, 0, 4, 13,
  8, 6, 4, 1, 3, 11, 15, 0, 5, 12, 2, 13, 9, 7, 10, 14,
  12, 15, 10, 4, 1, 5, 8, 7, 6, 2, 13, 14, 0, 3, 9, 11
]);

const RMD_SL_PTR: usize = memory.data<u8>([
  11, 14, 15, 12, 5, 8, 7, 9, 11, 13, 14, 15, 6, 7, 9, 8,
  7, 6, 8, 13, 11, 9, 7, 15, 7, 12, 15, 9, 11, 7, 13, 12,
  11, 13, 6, 7, 14, 9, 13, 15, 14, 8, 13, 6, 5, 12, 7, 5,
  11, 12, 14, 15, 14, 15, 9, 8, 9, 14, 5, 6, 8, 6, 5, 12,
  9, 15, 5, 11, 6, 8, 13, 12, 5, 12, 13, 14, 11, 8, 5, 6
]);

const RMD_SR_PTR: usize = memory.data<u8>([
  8, 9, 9, 11, 13, 15, 15, 5, 7, 7, 8, 11, 14, 14, 12, 6,
  9, 13, 15, 7, 12, 8, 9, 11, 7, 7, 12, 7, 6, 15, 13, 11,
  9, 7, 15, 11, 8, 6, 6, 14, 12, 13, 5, 14, 13, 13, 7, 5,
  15, 5, 8, 11, 14, 14, 6, 14, 6, 9, 12, 9, 12, 5, 15, 8,
  8, 5, 12, 9, 12, 5, 14, 6, 8, 13, 6, 5, 15, 13, 11, 11
]);

const RMD_X_PTR: usize = memory.data(16 * 4);
const RMD_STATE_PTR: usize = memory.data(5 * 4);
const RMD_BLOCK_PTR: usize = memory.data(64);

@inline
function readLE32(ptr: usize): u32 {
  return (
    <u32>load<u8>(ptr) |
    (<u32>load<u8>(ptr + 1) << 8) |
    (<u32>load<u8>(ptr + 2) << 16) |
    (<u32>load<u8>(ptr + 3) << 24)
  );
}

@inline
function writeLE32(ptr: usize, v: u32): void {
  store<u8>(ptr, <u8>v);
  store<u8>(ptr + 1, <u8>(v >>> 8));
  store<u8>(ptr + 2, <u8>(v >>> 16));
  store<u8>(ptr + 3, <u8>(v >>> 24));
}

@inline
function rmdRoundFunc(roundIdx: u32, x: u32, y: u32, z: u32): u32 {
  if (roundIdx == 0) return x ^ y ^ z;
  if (roundIdx == 1) return (x & y) | ((~x) & z);
  if (roundIdx == 2) return (x | (~y)) ^ z;
  if (roundIdx == 3) return (x & z) | (y & (~z));
  return x ^ (y | (~z));
}

function ripemd160Compress(blockPtr: usize): void {
  for (let i: usize = 0; i < 16; i++) {
    store<u32>(RMD_X_PTR + (i << 2), readLE32(blockPtr + (i << 2)));
  }

  let al = load<u32>(RMD_STATE_PTR + 0);
  let bl = load<u32>(RMD_STATE_PTR + 4);
  let cl = load<u32>(RMD_STATE_PTR + 8);
  let dl = load<u32>(RMD_STATE_PTR + 12);
  let el = load<u32>(RMD_STATE_PTR + 16);

  let ar = al;
  let br = bl;
  let cr = cl;
  let dr = dl;
  let er = el;

  for (let j: usize = 0; j < 80; j++) {
    const round = <u32>(j >>> 4);

    let kl: u32 = 0;
    let kr: u32 = 0;
    if (round == 0) {
      kl = 0x00000000;
      kr = 0x50a28be6;
    } else if (round == 1) {
      kl = 0x5a827999;
      kr = 0x5c4dd124;
    } else if (round == 2) {
      kl = 0x6ed9eba1;
      kr = 0x6d703ef3;
    } else if (round == 3) {
      kl = 0x8f1bbcdc;
      kr = 0x7a6d76e9;
    } else {
      kl = 0xa953fd4e;
      kr = 0x00000000;
    }

    const xl = load<u32>(RMD_X_PTR + (<usize>load<u8>(RMD_RL_PTR + j) << 2));
    const sl = <u32>load<u8>(RMD_SL_PTR + j);
    const tl = rotl<u32>(al + rmdRoundFunc(round, bl, cl, dl) + xl + kl, sl) + el;
    al = el;
    el = dl;
    dl = rotl<u32>(cl, 10);
    cl = bl;
    bl = tl;

    const xr = load<u32>(RMD_X_PTR + (<usize>load<u8>(RMD_RR_PTR + j) << 2));
    const sr = <u32>load<u8>(RMD_SR_PTR + j);
    const tr = rotl<u32>(ar + rmdRoundFunc(4 - round, br, cr, dr) + xr + kr, sr) + er;
    ar = er;
    er = dr;
    dr = rotl<u32>(cr, 10);
    cr = br;
    br = tr;
  }

  const h0 = load<u32>(RMD_STATE_PTR + 0);
  const h1 = load<u32>(RMD_STATE_PTR + 4);
  const h2 = load<u32>(RMD_STATE_PTR + 8);
  const h3 = load<u32>(RMD_STATE_PTR + 12);
  const h4 = load<u32>(RMD_STATE_PTR + 16);

  const t = h1 + cl + dr;
  store<u32>(RMD_STATE_PTR + 4, h2 + dl + er);
  store<u32>(RMD_STATE_PTR + 8, h3 + el + ar);
  store<u32>(RMD_STATE_PTR + 12, h4 + al + br);
  store<u32>(RMD_STATE_PTR + 16, h0 + bl + cr);
  store<u32>(RMD_STATE_PTR + 0, t);
}

export function ripemd160(inPtr: usize, len: usize, outPtr: usize): void {
  store<u32>(RMD_STATE_PTR + 0, 0x67452301);
  store<u32>(RMD_STATE_PTR + 4, 0xefcdab89);
  store<u32>(RMD_STATE_PTR + 8, 0x98badcfe);
  store<u32>(RMD_STATE_PTR + 12, 0x10325476);
  store<u32>(RMD_STATE_PTR + 16, 0xc3d2e1f0);

  let off: usize = 0;
  while (len - off >= 64) {
    ripemd160Compress(inPtr + off);
    off += 64;
  }

  let rem = len - off;
  for (let i: usize = 0; i < rem; i++) {
    store<u8>(RMD_BLOCK_PTR + i, load<u8>(inPtr + off + i));
  }
  store<u8>(RMD_BLOCK_PTR + rem, 0x80);
  rem++;
  if (rem > 56) {
    for (let i: usize = rem; i < 64; i++) {
      store<u8>(RMD_BLOCK_PTR + i, 0);
    }
    ripemd160Compress(RMD_BLOCK_PTR);
    rem = 0;
  }
  for (let i: usize = rem; i < 56; i++) {
    store<u8>(RMD_BLOCK_PTR + i, 0);
  }
  const bitLen: u64 = (<u64>len) << 3;
  writeLE32(RMD_BLOCK_PTR + 56, <u32>bitLen);
  writeLE32(RMD_BLOCK_PTR + 60, <u32>(bitLen >>> 32));
  ripemd160Compress(RMD_BLOCK_PTR);

  for (let i: usize = 0; i < 5; i++) {
    writeLE32(outPtr + (i << 2), load<u32>(RMD_STATE_PTR + (i << 2)));
  }
}
