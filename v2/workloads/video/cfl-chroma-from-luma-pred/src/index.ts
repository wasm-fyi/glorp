import "./abort";
import {
  AC_BUF,
  CB_PRED,
  CB_TARGET,
  CR_PRED,
  CR_TARGET,
  MAX_CW,
  estimateAlphaQ3Simd,
  predictCflBlockSimd,
  subsampleAndCenterSimd,
  synthesizeBlock,
} from "./cfl";

@inline
function fnv1a64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

function hashChromaBlock(h: u64, ptr: usize, cw: i32, ch: i32): u64 {
  for (let cy: i32 = 0; cy < ch; cy++) {
    const rowPtr = ptr + <usize>(cy * MAX_CW);
    for (let cx: i32 = 0; cx < cw; cx += 4) {
      const v = <u64>load<u32>(rowPtr + <usize>cx);
      h = fnv1a64(h, v);
    }
  }
  return h;
}

function verifyCflInvariants(): bool {
  // 1. Synthesize 8x8 chroma block with alpha_cb=8, alpha_cr=-6
  synthesizeBlock(8, 8, 0, 8, -6, 120, 136);
  const avg = subsampleAndCenterSimd(8, 8);
  if (avg <= 0) return false;

  // 2. Zero-mean AC check: sum of AC residuals must stay near zero
  let acSum: i32 = 0;
  for (let cy: i32 = 0; cy < 8; cy++) {
    for (let cx: i32 = 0; cx < 8; cx++) {
      acSum += <i32>load<i16>(AC_BUF + (<usize>(cy * MAX_CW + cx) << 1));
    }
  }
  if (acSum < -64 || acSum > 64) return false;

  // 3. Zero-alpha invariance: alpha=0 must yield constant dc_pred everywhere
  predictCflBlockSimd(CB_PRED, 120, 0, 8, 8);
  for (let cy: i32 = 0; cy < 8; cy++) {
    for (let cx: i32 = 0; cx < 8; cx++) {
      if (load<u8>(CB_PRED + <usize>(cy * MAX_CW + cx)) != 120) return false;
    }
  }

  // 4. Alpha regression recovers approximate true alpha sign and magnitude
  const estCb = estimateAlphaQ3Simd(CB_TARGET, 120, 8, 8);
  const estCr = estimateAlphaQ3Simd(CR_TARGET, 136, 8, 8);
  return estCb >= 5 && estCb <= 11 && estCr <= -3 && estCr >= -9;
}

export function benchmark(): u64 {
  if (!verifyCflInvariants()) {
    return 0xDEAD0001;
  }

  let digest: u64 = 14695981039346656037;

  // Evaluate AV1 CfL across 4x4, 8x8, 16x16, 32x32 chroma block geometries
  const sizes: StaticArray<i32> = [4, 8, 16, 32];
  for (let sIdx: i32 = 0; sIdx < sizes.length; sIdx++) {
    const dim = unchecked(sizes[sIdx]);
    for (let variant: i32 = 0; variant < 3; variant++) {
      const trueAlphaCb = 4 + variant * 4 - sIdx;
      const trueAlphaCr = -3 - variant * 3 + sIdx;
      const dcCb = 112 + variant * 11;
      const dcCr = 140 - variant * 9;

      synthesizeBlock(dim, dim, variant + sIdx, trueAlphaCb, trueAlphaCr, dcCb, dcCr);
      const lumaMeanQ3 = subsampleAndCenterSimd(dim, dim);
      const alphaCb = estimateAlphaQ3Simd(CB_TARGET, dcCb, dim, dim);
      const alphaCr = estimateAlphaQ3Simd(CR_TARGET, dcCr, dim, dim);

      predictCflBlockSimd(CB_PRED, dcCb, alphaCb, dim, dim);
      predictCflBlockSimd(CR_PRED, dcCr, alphaCr, dim, dim);

      // Accumulate SAD between CfL prediction and target chroma
      let sad: u64 = 0;
      for (let cy: i32 = 0; cy < dim; cy++) {
        for (let cx: i32 = 0; cx < dim; cx++) {
          const off = <usize>(cy * MAX_CW + cx);
          const db = <i32>load<u8>(CB_PRED + off) - <i32>load<u8>(CB_TARGET + off);
          const dr = <i32>load<u8>(CR_PRED + off) - <i32>load<u8>(CR_TARGET + off);
          sad += <u64>((db < 0 ? -db : db) + (dr < 0 ? -dr : dr));
        }
      }

      digest = fnv1a64(digest, <u64>lumaMeanQ3);
      digest = fnv1a64(digest, <u64>(alphaCb + 64));
      digest = fnv1a64(digest, <u64>(alphaCr + 64));
      digest = fnv1a64(digest, sad);
      digest = hashChromaBlock(digest, CB_PRED, dim, dim);
      digest = hashChromaBlock(digest, CR_PRED, dim, dim);
    }
  }

  return digest;
}
