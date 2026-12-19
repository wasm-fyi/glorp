import { BitReader } from "./bitstream";
import { decodePrefixValue } from "./bitstream";
import {
  buildCanonicalTree,
  readPrefixCodeTree,
  readSymbol,
  TREES_PER_GROUP,
} from "./huffman";
import { ColorCache, copyLZ77Pixels, planeCodeToDistance } from "./lz77";
import {
  applyInverseColorIndexing,
  applyInverseCrossColor,
  applyInversePredictor,
  applyInverseSubtractGreenSIMD,
  TRANSFORM_COLOR_INDEXING,
  TRANSFORM_CROSS_COLOR,
  TRANSFORM_PREDICTOR,
  TRANSFORM_SUBTRACT_GREEN,
} from "./transforms";

// Static decode buffers (zero heap pressure across repeated invocations)
export const MAX_PIXELS: i32 = 16384; // up to 128x128
export const DEC_PIXELS: usize = memory.data(MAX_PIXELS * 4);
export const DEC_SCRATCH: usize = memory.data(MAX_PIXELS * 4);
export const TRANSFORM_DATA_BUF: usize = memory.data(32768);
export const META_HUFF_GRID: usize = memory.data(4096 * 4);

const MAX_TRANSFORMS: i32 = 8;
const tfType: StaticArray<i32> = new StaticArray<i32>(MAX_TRANSFORMS);
const tfSizeBits: StaticArray<i32> = new StaticArray<i32>(MAX_TRANSFORMS);
const tfDataPtr: StaticArray<usize> = new StaticArray<usize>(MAX_TRANSFORMS);
const tfDataCount: StaticArray<i32> = new StaticArray<i32>(MAX_TRANSFORMS);
const tfOrigWidth: StaticArray<i32> = new StaticArray<i32>(MAX_TRANSFORMS);

export class DecodeResult {
  width: i32;
  height: i32;
  ok: bool;
  numTransforms: i32;
  lz77Matches: i32;
  cacheHits: i32;
  literals: i32;

  constructor() {
    this.width = 0;
    this.height = 0;
    this.ok = false;
    this.numTransforms = 0;
    this.lz77Matches = 0;
    this.cacheHits = 0;
    this.literals = 0;
  }
}

function decodeImageStream(
  br: BitReader,
  xsize: i32,
  ysize: i32,
  outPtr: usize,
  isTopLevel: bool,
  stats: DecodeResult | null
): void {
  let colorCacheBits = 0;
  let cache: ColorCache | null = null;
  if (br.readBits(1) == 1) {
    colorCacheBits = <i32>br.readBits(4);
    cache = new ColorCache(colorCacheBits);
  }
  const cacheSize = colorCacheBits > 0 ? 1 << colorCacheBits : 0;

  let huffBits = 0;
  let huffXSize = 1;
  let numHuffGroups = 1;
  let hasMetaHuff = false;

  if (isTopLevel && br.readBits(1) == 1) {
    hasMetaHuff = true;
    huffBits = <i32>br.readBits(3) + 2;
    huffXSize = (xsize + (1 << huffBits) - 1) >> huffBits;
    const huffYSize = (ysize + (1 << huffBits) - 1) >> huffBits;
    decodeImageStream(br, huffXSize, huffYSize, META_HUFF_GRID, false, null);
    let maxGroup = 0;
    for (let i = 0; i < huffXSize * huffYSize; i++) {
      const g = <i32>((load<u32>(META_HUFF_GRID + <usize>(i * 4)) >> 8) & 0xffff);
      if (g > maxGroup) maxGroup = g;
    }
    numHuffGroups = maxGroup + 1;
  }

  // Read prefix code trees for each Huffman group (slot base = groupId * 5)
  // For sub-images (meta/transform), use slots starting at 64 so top-level trees aren't clobbered
  const slotOffset = isTopLevel ? 0 : 64;
  const greenAlphabet = 256 + 24 + cacheSize;
  for (let g = 0; g < numHuffGroups; g++) {
    const base = slotOffset + g * TREES_PER_GROUP;
    readPrefixCodeTree(br, base + 0, greenAlphabet); // Green + Length + ColorCache
    readPrefixCodeTree(br, base + 1, 256);           // Red
    readPrefixCodeTree(br, base + 2, 256);           // Blue
    readPrefixCodeTree(br, base + 3, 256);           // Alpha
    readPrefixCodeTree(br, base + 4, 40);            // Distance
  }

  const total = xsize * ysize;
  let pos = 0;
  let x = 0;
  let y = 0;

  while (pos < total) {
    let groupId = 0;
    if (hasMetaHuff) {
      const tileIdx = (y >> huffBits) * huffXSize + (x >> huffBits);
      groupId = <i32>((load<u32>(META_HUFF_GRID + <usize>(tileIdx * 4)) >> 8) & 0xffff);
    }
    const base = slotOffset + groupId * TREES_PER_GROUP;

    const greenSym = readSymbol(br, base + 0);
    if (greenSym < 256) {
      const r = <u32>readSymbol(br, base + 1);
      const b = <u32>readSymbol(br, base + 2);
      const a = <u32>readSymbol(br, base + 3);
      const argb: u32 = (a << 24) | (r << 16) | (<u32>greenSym << 8) | b;
      store<u32>(outPtr + <usize>(pos * 4), argb);
      if (cache !== null) cache.insert(argb);
      if (stats !== null) stats.literals++;
      pos++;
      x++;
      if (x >= xsize) {
        x = 0;
        y++;
      }
    } else if (greenSym < 256 + 24) {
      const lenPrefix = greenSym - 256;
      const len = decodePrefixValue(br, lenPrefix);
      const distPrefix = readSymbol(br, base + 4);
      const planeCode = decodePrefixValue(br, distPrefix);
      const dist = planeCodeToDistance(xsize, planeCode);
      const safeLen = pos + len <= total ? len : total - pos;
      copyLZ77Pixels(outPtr, pos, dist, safeLen, cache);
      if (stats !== null) stats.lz77Matches++;
      pos += safeLen;
      x += safeLen;
      while (x >= xsize) {
        x -= xsize;
        y++;
      }
    } else {
      const cacheIdx = greenSym - (256 + 24);
      const argb = cache !== null ? cache.lookup(cacheIdx) : 0;
      store<u32>(outPtr + <usize>(pos * 4), argb);
      if (cache !== null) cache.insert(argb);
      if (stats !== null) stats.cacheHits++;
      pos++;
      x++;
      if (x >= xsize) {
        x = 0;
        y++;
      }
    }
  }
}

export function decodeVP8L(bitstreamPtr: usize, byteLen: i32, outPixels: usize): DecodeResult {
  const res = new DecodeResult();
  const br = new BitReader(bitstreamPtr, byteLen);

  // VP8L signature byte 0x2f
  const sig = br.readBits(8);
  if (sig != 0x2f) return res;

  const origWidth = <i32>br.readBits(14) + 1;
  const origHeight = <i32>br.readBits(14) + 1;
  const _alphaUsed = br.readBits(1);
  const version = br.readBits(3);
  if (version != 0) return res;

  res.width = origWidth;
  res.height = origHeight;

  let curWidth = origWidth;
  let numTransforms = 0;
  let tfOffset: usize = 0;

  while (br.readBits(1) == 1 && numTransforms < MAX_TRANSFORMS) {
    const tType = <i32>br.readBits(2);
    tfType[numTransforms] = tType;
    tfOrigWidth[numTransforms] = curWidth;

    if (tType == TRANSFORM_PREDICTOR || tType == TRANSFORM_CROSS_COLOR) {
      const sizeBits = <i32>br.readBits(3) + 2;
      const tw = (curWidth + (1 << sizeBits) - 1) >> sizeBits;
      const th = (origHeight + (1 << sizeBits) - 1) >> sizeBits;
      const ptr = TRANSFORM_DATA_BUF + tfOffset;
      decodeImageStream(br, tw, th, ptr, false, null);
      tfSizeBits[numTransforms] = sizeBits;
      tfDataPtr[numTransforms] = ptr;
      tfDataCount[numTransforms] = tw * th;
      tfOffset += <usize>(tw * th * 4);
    } else if (tType == TRANSFORM_COLOR_INDEXING) {
      const palSize = <i32>br.readBits(8) + 1;
      const ptr = TRANSFORM_DATA_BUF + tfOffset;
      decodeImageStream(br, palSize, 1, ptr, false, null);
      // Delta-decode palette entries
      for (let i = 1; i < palSize; i++) {
        const prev = load<u32>(ptr + <usize>((i - 1) * 4));
        const cur = load<u32>(ptr + <usize>(i * 4));
        const a = (((prev >> 24) + (cur >> 24)) & 0xff) << 24;
        const r = ((((prev >> 16) & 0xff) + ((cur >> 16) & 0xff)) & 0xff) << 16;
        const g = ((((prev >> 8) & 0xff) + ((cur >> 8) & 0xff)) & 0xff) << 8;
        const b = (prev + cur) & 0xff;
        store<u32>(ptr + <usize>(i * 4), a | r | g | b);
      }
      tfSizeBits[numTransforms] = palSize;
      tfDataPtr[numTransforms] = ptr;
      tfDataCount[numTransforms] = palSize;
      tfOffset += <usize>(palSize * 4);

      let widthBits = 0;
      if (palSize <= 2) widthBits = 3;
      else if (palSize <= 4) widthBits = 2;
      else if (palSize <= 16) widthBits = 1;
      if (widthBits > 0) {
        curWidth = (curWidth + (1 << widthBits) - 1) >> widthBits;
      }
    } else {
      // SUBTRACT_GREEN has no extra bitstream data
      tfSizeBits[numTransforms] = 0;
      tfDataPtr[numTransforms] = 0;
      tfDataCount[numTransforms] = 0;
    }
    numTransforms++;
  }

  res.numTransforms = numTransforms;

  // Decode main transformed image stream
  decodeImageStream(br, curWidth, origHeight, outPixels, true, res);

  // Invert transforms in reverse order of appearance
  for (let t = numTransforms - 1; t >= 0; t--) {
    const tType = tfType[t];
    if (tType == TRANSFORM_PREDICTOR) {
      applyInversePredictor(outPixels, curWidth, origHeight, tfSizeBits[t], tfDataPtr[t]);
    } else if (tType == TRANSFORM_CROSS_COLOR) {
      applyInverseCrossColor(outPixels, curWidth, origHeight, tfSizeBits[t], tfDataPtr[t]);
    } else if (tType == TRANSFORM_SUBTRACT_GREEN) {
      applyInverseSubtractGreenSIMD(outPixels, curWidth * origHeight);
    } else if (tType == TRANSFORM_COLOR_INDEXING) {
      const targetW = tfOrigWidth[t];
      applyInverseColorIndexing(
        outPixels,
        curWidth,
        targetW,
        origHeight,
        tfDataPtr[t],
        tfSizeBits[t],
        DEC_SCRATCH
      );
      curWidth = targetW;
    }
  }

  res.ok = true;
  return res;
}
