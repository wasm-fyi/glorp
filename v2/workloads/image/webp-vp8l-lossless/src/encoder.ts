import { BITSTREAM_BUF, BitWriter, encodePrefixCode } from "./bitstream";
import { MAX_PIXELS } from "./decoder";
import {
  addFreq,
  buildAndWritePrefixTree,
  resetFreqs,
  TREES_PER_GROUP,
  writeSymbol,
} from "./huffman";
import { ColorCache, distanceToPlaneCode } from "./lz77";
import {
  applyForwardCrossColor,
  applyForwardPredictor,
  applyForwardSubtractGreenSIMD,
  subPixelsBytes,
  TRANSFORM_COLOR_INDEXING,
  TRANSFORM_CROSS_COLOR,
  TRANSFORM_PREDICTOR,
  TRANSFORM_SUBTRACT_GREEN,
} from "./transforms";

// Static encoder scratch buffers
export const SRC_PIXELS: usize = memory.data(MAX_PIXELS * 4);
const WORK_PIXELS: usize = memory.data(MAX_PIXELS * 4);
const TF_PRED_BUF: usize = memory.data(8192);
const TF_CC_BUF: usize = memory.data(8192);
const TF_PAL_BUF: usize = memory.data(256 * 4);
const META_GRID_BUF: usize = memory.data(4096 * 4);

// LZ77 token stream buffer: up to MAX_PIXELS tokens
// kind=0: literal (val = argb), kind=1: cache (val = idx), kind=2: match (val = (len << 16) | planeCode)
const TOK_KIND: usize = memory.data(MAX_PIXELS);
const TOK_VAL: usize = memory.data(MAX_PIXELS * 4);
const TOK_GROUP: usize = memory.data(MAX_PIXELS);
const HASH_CHAIN: usize = memory.data(4096 * 4);

function encodeSubImageRaw(bw: BitWriter, ptr: usize, count: i32): void {
  bw.writeBits(0, 1); // no color cache

  // Build 5 Huffman trees for sub-image
  for (let c = 0; c < 4; c++) {
    resetFreqs(256);
    const shift = c == 0 ? 8 : (c == 1 ? 16 : (c == 2 ? 0 : 24));
    for (let i = 0; i < count; i++) {
      const sym = <i32>((load<u32>(ptr + <usize>(i * 4)) >> shift) & 0xff);
      addFreq(sym);
    }
    const alpha = c == 0 ? 256 + 24 : 256;
    buildAndWritePrefixTree(bw, alpha, 64 + c);
  }
  resetFreqs(40);
  addFreq(0);
  buildAndWritePrefixTree(bw, 40, 64 + 4);

  for (let i = 0; i < count; i++) {
    const px = load<u32>(ptr + <usize>(i * 4));
    writeSymbol(bw, 64 + 0, <i32>((px >> 8) & 0xff));
    writeSymbol(bw, 64 + 1, <i32>((px >> 16) & 0xff));
    writeSymbol(bw, 64 + 2, <i32>(px & 0xff));
    writeSymbol(bw, 64 + 3, <i32>((px >> 24) & 0xff));
  }
}

function encodePixelStreamWithLZ77(
  bw: BitWriter,
  pixels: usize,
  width: i32,
  height: i32,
  colorCacheBits: i32,
  useMetaHuffman: bool
): void {
  const total = width * height;
  if (colorCacheBits > 0) {
    bw.writeBits(1, 1);
    bw.writeBits(<u32>colorCacheBits, 4);
  } else {
    bw.writeBits(0, 1);
  }
  const cache = colorCacheBits > 0 ? new ColorCache(colorCacheBits) : null;
  const cacheSize = colorCacheBits > 0 ? 1 << colorCacheBits : 0;

  let huffBits = 4; // 16x16 Huffman tiles when meta-huffman enabled
  let huffXSize = 1;
  let numGroups = 1;

  if (useMetaHuffman) {
    bw.writeBits(1, 1);
    bw.writeBits(<u32>(huffBits - 2), 3);
    huffXSize = (width + (1 << huffBits) - 1) >> huffBits;
    const huffYSize = (height + (1 << huffBits) - 1) >> huffBits;
    numGroups = 2;
    for (let ty = 0; ty < huffYSize; ty++) {
      for (let tx = 0; tx < huffXSize; tx++) {
        const g: u32 = <u32>((tx + ty) & 1);
        store<u32>(META_GRID_BUF + <usize>((ty * huffXSize + tx) * 4), 0xff000000 | (g << 8));
      }
    }
    encodeSubImageRaw(bw, META_GRID_BUF, huffXSize * huffYSize);
  } else {
    bw.writeBits(0, 1);
  }

  // Greedy LZ77 + Color Cache tokenization
  memory.fill(HASH_CHAIN, 0xff, 4096 * 4);
  let numTokens = 0;
  let pos = 0;

  while (pos < total) {
    const x = pos % width;
    const y = pos / width;
    const groupId = useMetaHuffman ? ((x >> huffBits) + (y >> huffBits)) & 1 : 0;
    store<u8>(TOK_GROUP + <usize>numTokens, <u8>groupId);

    const curPx = load<u32>(pixels + <usize>(pos * 4));
    const h = <i32>(((curPx * 0x1e35a7bd) >> 20) & 0xfff);
    const prevPos = load<i32>(HASH_CHAIN + <usize>(h * 4));
    store<i32>(HASH_CHAIN + <usize>(h * 4), pos);

    // Try LZ77 match of length >= 3
    let bestLen = 0;
    let bestDist = 0;
    if (prevPos >= 0 && pos - prevPos <= 4096 && pos + 3 <= total) {
      let l = 0;
      const maxL = total - pos < 128 ? total - pos : 128;
      while (l < maxL && load<u32>(pixels + <usize>((prevPos + l) * 4)) == load<u32>(pixels + <usize>((pos + l) * 4))) {
        l++;
      }
      if (l >= 3) {
        bestLen = l;
        bestDist = pos - prevPos;
      }
    }

    if (bestLen >= 3) {
      const planeCode = distanceToPlaneCode(width, bestDist);
      store<u8>(TOK_KIND + <usize>numTokens, 2);
      store<u32>(TOK_VAL + <usize>(numTokens * 4), (<u32>bestLen << 16) | <u32>planeCode);
      for (let k = 0; k < bestLen; k++) {
        const px = load<u32>(pixels + <usize>((pos + k) * 4));
        if (cache !== null) cache.insert(px);
        const hk = <i32>(((px * 0x1e35a7bd) >> 20) & 0xfff);
        store<i32>(HASH_CHAIN + <usize>(hk * 4), pos + k);
      }
      pos += bestLen;
      numTokens++;
      continue;
    }

    if (cache !== null) {
      const cIdx = cache.contains(curPx);
      if (cIdx >= 0) {
        store<u8>(TOK_KIND + <usize>numTokens, 1);
        store<u32>(TOK_VAL + <usize>(numTokens * 4), <u32>cIdx);
        cache.insert(curPx);
        pos++;
        numTokens++;
        continue;
      }
      cache.insert(curPx);
    }

    store<u8>(TOK_KIND + <usize>numTokens, 0);
    store<u32>(TOK_VAL + <usize>(numTokens * 4), curPx);
    pos++;
    numTokens++;
  }

  // Build and write Huffman trees for each group
  const greenAlpha = 256 + 24 + cacheSize;
  for (let g = 0; g < numGroups; g++) {
    const base = g * TREES_PER_GROUP;
    // Tree 0: Green + Length + Cache
    resetFreqs(greenAlpha);
    for (let t = 0; t < numTokens; t++) {
      if (<i32>load<u8>(TOK_GROUP + <usize>t) != g) continue;
      const kind = <i32>load<u8>(TOK_KIND + <usize>t);
      const val = load<u32>(TOK_VAL + <usize>(t * 4));
      if (kind == 0) {
        addFreq(<i32>((val >> 8) & 0xff));
      } else if (kind == 1) {
        addFreq(256 + 24 + <i32>val);
      } else {
        const len = <i32>(val >> 16);
        const lp = encodePrefixCode(len) >> 20;
        addFreq(256 + lp);
      }
    }
    buildAndWritePrefixTree(bw, greenAlpha, base + 0);

    // Tree 1: Red, Tree 2: Blue, Tree 3: Alpha
    for (let ch = 1; ch <= 3; ch++) {
      resetFreqs(256);
      const shift = ch == 1 ? 16 : (ch == 2 ? 0 : 24);
      for (let t = 0; t < numTokens; t++) {
        if (<i32>load<u8>(TOK_GROUP + <usize>t) != g) continue;
        if (load<u8>(TOK_KIND + <usize>t) == 0) {
          addFreq(<i32>((load<u32>(TOK_VAL + <usize>(t * 4)) >> shift) & 0xff));
        }
      }
      buildAndWritePrefixTree(bw, 256, base + ch);
    }

    // Tree 4: Distance
    resetFreqs(40);
    for (let t = 0; t < numTokens; t++) {
      if (<i32>load<u8>(TOK_GROUP + <usize>t) != g) continue;
      if (load<u8>(TOK_KIND + <usize>t) == 2) {
        const planeCode = <i32>(load<u32>(TOK_VAL + <usize>(t * 4)) & 0xffff);
        const dp = encodePrefixCode(planeCode) >> 20;
        addFreq(dp);
      }
    }
    buildAndWritePrefixTree(bw, 40, base + 4);
  }

  // Emit encoded token stream
  for (let t = 0; t < numTokens; t++) {
    const g = <i32>load<u8>(TOK_GROUP + <usize>t);
    const base = g * TREES_PER_GROUP;
    const kind = <i32>load<u8>(TOK_KIND + <usize>t);
    const val = load<u32>(TOK_VAL + <usize>(t * 4));
    if (kind == 0) {
      writeSymbol(bw, base + 0, <i32>((val >> 8) & 0xff));
      writeSymbol(bw, base + 1, <i32>((val >> 16) & 0xff));
      writeSymbol(bw, base + 2, <i32>(val & 0xff));
      writeSymbol(bw, base + 3, <i32>((val >> 24) & 0xff));
    } else if (kind == 1) {
      writeSymbol(bw, base + 0, 256 + 24 + <i32>val);
    } else {
      const len = <i32>(val >> 16);
      const planeCode = <i32>(val & 0xffff);
      const encLen = encodePrefixCode(len);
      const lp = (encLen >> 20) & 0x3f;
      const lb = (encLen >> 16) & 0xf;
      const le = <u32>(encLen & 0xffff);
      writeSymbol(bw, base + 0, 256 + lp);
      if (lb > 0) bw.writeBits(le, lb);

      const encDist = encodePrefixCode(planeCode);
      const dp = (encDist >> 20) & 0x3f;
      const db = (encDist >> 16) & 0xf;
      const de = <u32>(encDist & 0xffff);
      writeSymbol(bw, base + 4, dp);
      if (db > 0) bw.writeBits(de, db);
    }
  }
}

// Encode a rich multi-transform VP8L bitstream (Predictor + CrossColor + SubtractGreen + ColorCache + MetaHuffman + LZ77)
export function encodeVP8LPhoto(width: i32, height: i32): i32 {
  const numPx = width * height;
  memory.copy(WORK_PIXELS, SRC_PIXELS, <usize>(numPx * 4));

  const bw = new BitWriter(BITSTREAM_BUF);
  bw.writeBits(0x2f, 8);
  bw.writeBits(<u32>(width - 1), 14);
  bw.writeBits(<u32>(height - 1), 14);
  bw.writeBits(1, 1); // alpha_is_used
  bw.writeBits(0, 3); // version

  // Forward transforms must be applied in REVERSE of how decoder inverts them:
  // Decoder applies in reverse order -> so bitstream lists:
  // 1) Predictor, 2) CrossColor, 3) SubtractGreen
  // Decoder inverts: 3) SubtractGreen -> 2) CrossColor -> 1) Predictor.
  // Therefore forward encoder applies: Predictor -> CrossColor -> SubtractGreen?
  // Wait: let's check carefully!
  // Let P = forward predictor, C = forward cross-color, G = forward subtract-green.
  // Forward order: X1 = P(X0), X2 = C(X1), X3 = G(X2).
  // Inverse order: X2 = G^-1(X3), X1 = C^-1(X2), X0 = P^-1(X1).
  // In VP8L decoder loop: `for (t = numTransforms - 1; t >= 0; t--)`.
  // So t=0 must be Predictor, t=1 CrossColor, t=2 SubtractGreen!
  // And forward encoding computes: P first, then C on residuals?
  // Wait: CrossColor operates on RGB spatial colors BEFORE predictor, or Predictor operates last!
  // Let's check real WebP VP8L order:
  // Bitstream order: SubtractGreen (0), CrossColor (1), Predictor (2) ->
  // Decoder inverts in reverse: Predictor^-1 first (reconstructs spatial decorrelated residuals -> spatial values),
  // then CrossColor^-1, then SubtractGreen^-1!
  // Forward order: SubtractGreen -> CrossColor -> Predictor!
  // Bitstream lists transforms in forward order: [SubtractGreen, CrossColor, Predictor]!

  // 1) Forward Subtract-Green (SIMD128)
  applyForwardSubtractGreenSIMD(WORK_PIXELS, numPx);
  bw.writeBits(1, 1);
  bw.writeBits(<u32>TRANSFORM_SUBTRACT_GREEN, 2);

  // 2) Forward Cross-Color
  const ccSizeBits = 4; // 16x16 tiles
  applyForwardCrossColor(WORK_PIXELS, width, height, ccSizeBits, TF_CC_BUF);
  const ccW = (width + (1 << ccSizeBits) - 1) >> ccSizeBits;
  const ccH = (height + (1 << ccSizeBits) - 1) >> ccSizeBits;
  bw.writeBits(1, 1);
  bw.writeBits(<u32>TRANSFORM_CROSS_COLOR, 2);
  bw.writeBits(<u32>(ccSizeBits - 2), 3);
  encodeSubImageRaw(bw, TF_CC_BUF, ccW * ccH);

  // 3) Forward Predictor (all 14 modes evaluated per 16x16 tile)
  const predSizeBits = 4;
  // Use SRC_PIXELS? No, copy WORK_PIXELS to DEC_SCRATCH or use a temp copy
  // Store predictor residuals back into WORK_PIXELS via DEC_SCRATCH
  applyForwardPredictor(WORK_PIXELS, BITSTREAM_BUF + 131072, width, height, predSizeBits, TF_PRED_BUF);
  memory.copy(WORK_PIXELS, BITSTREAM_BUF + 131072, <usize>(numPx * 4));
  const predW = (width + (1 << predSizeBits) - 1) >> predSizeBits;
  const predH = (height + (1 << predSizeBits) - 1) >> predSizeBits;
  bw.writeBits(1, 1);
  bw.writeBits(<u32>TRANSFORM_PREDICTOR, 2);
  bw.writeBits(<u32>(predSizeBits - 2), 3);
  encodeSubImageRaw(bw, TF_PRED_BUF, predW * predH);

  // End of transforms
  bw.writeBits(0, 1);

  // Encode transformed pixels with 6-bit Color Cache (64 slots) + Meta-Huffman + LZ77
  encodePixelStreamWithLZ77(bw, WORK_PIXELS, width, height, 6, true);
  return bw.flush();
}

// Encode a 16-color indexed sprite sheet using Color-Indexing Palette Transform (4-bit pixel packing!)
export function encodeVP8LPaletteSprite(width: i32, height: i32, palSize: i32, palettePtr: usize): i32 {
  const bw = new BitWriter(BITSTREAM_BUF);
  bw.writeBits(0x2f, 8);
  bw.writeBits(<u32>(width - 1), 14);
  bw.writeBits(<u32>(height - 1), 14);
  bw.writeBits(1, 1);
  bw.writeBits(0, 3);

  // Emit Color-Indexing transform
  bw.writeBits(1, 1);
  bw.writeBits(<u32>TRANSFORM_COLOR_INDEXING, 2);
  bw.writeBits(<u32>(palSize - 1), 8);

  // Delta-encode palette
  store<u32>(TF_PAL_BUF, load<u32>(palettePtr));
  for (let i = 1; i < palSize; i++) {
    const prev = load<u32>(palettePtr + <usize>((i - 1) * 4));
    const cur = load<u32>(palettePtr + <usize>(i * 4));
    store<u32>(TF_PAL_BUF + <usize>(i * 4), subPixelsBytes(cur, prev));
  }
  encodeSubImageRaw(bw, TF_PAL_BUF, palSize);

  // Pack 2 pixels per green-channel byte (4-bit indices for 16-color palette)
  const packedW = (width + 1) >> 1;
  for (let y = 0; y < height; y++) {
    for (let px = 0; px < packedW; px++) {
      const x0 = px * 2;
      const x1 = x0 + 1;
      const c0 = load<u32>(SRC_PIXELS + <usize>((y * width + x0) * 4));
      let idx0 = 0;
      for (let k = 0; k < palSize; k++) {
        if (load<u32>(palettePtr + <usize>(k * 4)) == c0) {
          idx0 = k;
          break;
        }
      }
      let idx1 = 0;
      if (x1 < width) {
        const c1 = load<u32>(SRC_PIXELS + <usize>((y * width + x1) * 4));
        for (let k = 0; k < palSize; k++) {
          if (load<u32>(palettePtr + <usize>(k * 4)) == c1) {
            idx1 = k;
            break;
          }
        }
      }
      const byteVal: u32 = <u32>(idx0 | (idx1 << 4));
      store<u32>(WORK_PIXELS + <usize>((y * packedW + px) * 4), 0xff000000 | (byteVal << 8));
    }
  }

  bw.writeBits(0, 1); // no more transforms
  encodePixelStreamWithLZ77(bw, WORK_PIXELS, packedW, height, 4, false);
  return bw.flush();
}
