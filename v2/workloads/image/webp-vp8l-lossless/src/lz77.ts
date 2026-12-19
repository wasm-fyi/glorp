// VP8L Color Cache & 2D-Distance-Mapped LZ77 Engine

export const COLOR_CACHE_HASH_MUL: u32 = 0x1e35a7bd;
export const MAX_COLOR_CACHE_SIZE: i32 = 1 << 11; // 2048 entries max
export const COLOR_CACHE_BUF: usize = memory.data(MAX_COLOR_CACHE_SIZE * 4);

// VP8L 2D proximity distance lookup table (120 entries: (dx << 8) | (dy + 8))
// Encodes spiral neighborhood around current pixel for 2D spatial LZ77 matches
const DIST_MAP_DX: StaticArray<i8> = [
  0, 1, 1, -1, 0, 2, 1, -1, 2, -2, 2, -2, 0, 3, 1, -1,
  3, -3, 2, -2, 3, -3, 0, 4, 1, -1, 4, -4, 3, -3, 2, -2,
  4, -4, 0, 5, 1, -1, 5, -5, 4, -4, 2, -2, 3, -3, 5, -5,
  0, 6, 1, -1, 6, -6, 5, -5, 4, -4, 2, -2, 3, -3, 6, -6,
  0, 7, 1, -1, 7, -7, 6, -6, 5, -5, 4, -4, 2, -2, 3, -3,
  7, -7, 0, 8, 1, -1, 8, -8, 7, -7, 6, -6, 5, -5, 4, -4,
  2, -2, 3, -3, 8, -8, 0, 9, 1, -1, 9, -9, 8, -8, 7, -7,
  6, -6, 5, -5, 4, -4, 2, -2,
];

const DIST_MAP_DY: StaticArray<i8> = [
  1, 0, 1, 1, 2, 0, 2, 2, 1, 1, 2, 2, 3, 0, 3, 3,
  1, 1, 3, 3, 2, 2, 4, 0, 4, 4, 1, 1, 3, 3, 4, 4,
  2, 2, 5, 0, 5, 5, 1, 1, 3, 3, 5, 5, 4, 4, 2, 2,
  6, 0, 6, 6, 1, 1, 3, 3, 4, 4, 6, 6, 5, 5, 2, 2,
  7, 0, 7, 7, 1, 1, 3, 3, 4, 4, 5, 5, 7, 7, 6, 6,
  2, 2, 8, 0, 8, 8, 1, 1, 3, 3, 4, 4, 5, 5, 6, 6,
  8, 8, 7, 7, 2, 2, 9, 0, 9, 9, 1, 1, 3, 3, 4, 4,
  5, 5, 6, 6, 7, 7, 9, 9,
];

export class ColorCache {
  bits: i32;
  shift: i32;

  constructor(bits: i32) {
    this.bits = bits;
    this.shift = 32 - bits;
    if (bits > 0) {
      memory.fill(COLOR_CACHE_BUF, 0, <usize>((1 << bits) * 4));
    }
  }

  @inline
  hash(argb: u32): i32 {
    return <i32>((argb * COLOR_CACHE_HASH_MUL) >> <u32>this.shift);
  }

  @inline
  lookup(idx: i32): u32 {
    return load<u32>(COLOR_CACHE_BUF + <usize>(idx * 4));
  }

  @inline
  insert(argb: u32): void {
    const idx = this.hash(argb);
    store<u32>(COLOR_CACHE_BUF + <usize>(idx * 4), argb);
  }

  @inline
  contains(argb: u32): i32 {
    const idx = this.hash(argb);
    return load<u32>(COLOR_CACHE_BUF + <usize>(idx * 4)) == argb ? idx : -1;
  }
}

@inline
export function planeCodeToDistance(xsize: i32, planeCode: i32): i32 {
  if (planeCode > 120) {
    return planeCode - 120;
  }
  const dx = <i32>DIST_MAP_DX[planeCode - 1];
  const dy = <i32>DIST_MAP_DY[planeCode - 1];
  const dist = dx + dy * xsize;
  return dist < 1 ? 1 : dist;
}

@inline
export function distanceToPlaneCode(xsize: i32, dist: i32): i32 {
  const yoffset = dist / xsize;
  const xoffset = dist - yoffset * xsize;
  if (xoffset <= 8 && yoffset < 8) {
    // Search 2D spiral neighborhood table
    for (let i = 0; i < 120; i++) {
      if (<i32>DIST_MAP_DX[i] == xoffset && <i32>DIST_MAP_DY[i] == yoffset) {
        return i + 1;
      }
    }
  }
  return dist + 120;
}

@inline
export function copyLZ77Pixels(pixels: usize, pos: i32, dist: i32, len: i32, cache: ColorCache | null): void {
  let src = pos - dist;
  if (src < 0) src = 0;
  for (let k = 0; k < len; k++) {
    const px = load<u32>(pixels + <usize>((src + k) * 4));
    store<u32>(pixels + <usize>((pos + k) * 4), px);
    if (cache !== null) {
      cache.insert(px);
    }
  }
}
