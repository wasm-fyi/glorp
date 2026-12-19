// OpenType CFF Stem Hints, Blue Zones, and HintMask Zone Mapper

export const MAX_STEMS: i32 = 96; // CFF Type-2 spec limit: 96 total hstem + vstem hints
export const MAX_BLUE_ZONES: i32 = 7;

// Stem entry layout (16 bytes): edge0 (f32), edge1 (f32), snapped0 (f32), snapped1 (f32)
const STEM_BUF: usize = memory.data(MAX_STEMS * 16);
// Active stem mask bitfield (96 bits = 3 x u32)
const MASK_WORDS: usize = memory.data(16);
// Blue zone table: pairs of (bottom, top, flat_pos, overshoot) in font units (7 * 16 bytes)
const BLUE_ZONES: usize = memory.data(MAX_BLUE_ZONES * 16);

let hStemCount: i32 = 0;
let vStemCount: i32 = 0;
let blueCount: i32 = 0;
let currentScale: f32 = 1.0;

export function hintsReset(scale: f32): void {
  hStemCount = 0;
  vStemCount = 0;
  currentScale = scale;
  store<u32>(MASK_WORDS, 0xFFFFFFFF);
  store<u32>(MASK_WORDS + 4, 0xFFFFFFFF);
  store<u32>(MASK_WORDS + 8, 0xFFFFFFFF);
}

export function initStandardBlueZones(): void {
  blueCount = 4;
  // Baseline overshoot [-16, 0]
  store<f32>(BLUE_ZONES + 0, -16.0);
  store<f32>(BLUE_ZONES + 4, 0.0);
  store<f32>(BLUE_ZONES + 8, 0.0);
  // x-height [520, 536]
  store<f32>(BLUE_ZONES + 16, 520.0);
  store<f32>(BLUE_ZONES + 20, 536.0);
  store<f32>(BLUE_ZONES + 24, 520.0);
  // Cap-height [700, 718]
  store<f32>(BLUE_ZONES + 32, 700.0);
  store<f32>(BLUE_ZONES + 36, 718.0);
  store<f32>(BLUE_ZONES + 40, 700.0);
  // Ascender [740, 756]
  store<f32>(BLUE_ZONES + 48, 740.0);
  store<f32>(BLUE_ZONES + 52, 756.0);
  store<f32>(BLUE_ZONES + 56, 740.0);
}

@inline
function roundPx(v: f32): f32 {
  return Mathf.floor(v + 0.5);
}

function snapBluePosition(pos: f32): f32 {
  for (let i: i32 = 0; i < blueCount; i++) {
    const off = <usize>i * 16;
    const b0 = load<f32>(BLUE_ZONES + off);
    const b1 = load<f32>(BLUE_ZONES + off + 4);
    if (pos >= b0 && pos <= b1) {
      const flat = load<f32>(BLUE_ZONES + off + 8);
      return roundPx(flat * currentScale) / currentScale;
    }
  }
  return roundPx(pos * currentScale) / currentScale;
}

export function addHStem(edge0: f32, edge1: f32): void {
  const total = hStemCount + vStemCount;
  if (total >= MAX_STEMS) return;
  // Insert into hstem range [0..hStemCount)
  const off = <usize>hStemCount * 16;
  const s0 = snapBluePosition(edge0);
  const widthPx = Mathf.max(1.0, roundPx((edge1 - edge0) * currentScale));
  const s1 = s0 + widthPx / currentScale;
  store<f32>(STEM_BUF + off, edge0);
  store<f32>(STEM_BUF + off + 4, edge1);
  store<f32>(STEM_BUF + off + 8, s0);
  store<f32>(STEM_BUF + off + 12, s1);
  hStemCount++;
}

export function addVStem(edge0: f32, edge1: f32): void {
  const total = hStemCount + vStemCount;
  if (total >= MAX_STEMS) return;
  const idx = hStemCount + vStemCount;
  const off = <usize>idx * 16;
  const s0 = roundPx(edge0 * currentScale) / currentScale;
  const widthPx = Mathf.max(1.0, roundPx((edge1 - edge0) * currentScale));
  const s1 = s0 + widthPx / currentScale;
  store<f32>(STEM_BUF + off, edge0);
  store<f32>(STEM_BUF + off + 4, edge1);
  store<f32>(STEM_BUF + off + 8, s0);
  store<f32>(STEM_BUF + off + 12, s1);
  vStemCount++;
}

export function getTotalStemCount(): i32 {
  return hStemCount + vStemCount;
}

export function getMaskByteCount(): i32 {
  const n = hStemCount + vStemCount;
  return (n + 7) >> 3;
}

export function applyHintMaskBytes(maskData: usize, byteLen: i32): void {
  store<u32>(MASK_WORDS, 0);
  store<u32>(MASK_WORDS + 4, 0);
  store<u32>(MASK_WORDS + 8, 0);
  const total = hStemCount + vStemCount;
  for (let b: i32 = 0; b < byteLen; b++) {
    const byteVal: i32 = <i32>load<u8>(maskData + <usize>b);
    for (let bit: i32 = 0; bit < 8; bit++) {
      const stemIdx = (b << 3) + bit;
      if (stemIdx >= total) break;
      if ((byteVal & (0x80 >> bit)) !== 0) {
        const wIdx = <usize>(stemIdx >> 5) * 4;
        const w = load<u32>(MASK_WORDS + wIdx);
        store<u32>(MASK_WORDS + wIdx, w | (1 << (stemIdx & 31)));
      }
    }
  }
}

@inline
function isStemActive(idx: i32): bool {
  const w = load<u32>(MASK_WORDS + <usize>(idx >> 5) * 4);
  return (w & (1 << (idx & 31))) !== 0;
}

function mapCoordRange(val: f32, startIdx: i32, endIdx: i32): f32 {
  let prevOrig: f32 = -1e9;
  let prevSnap: f32 = -1e9;
  for (let i: i32 = startIdx; i < endIdx; i++) {
    if (!isStemActive(i)) continue;
    const off = <usize>i * 16;
    const e0 = load<f32>(STEM_BUF + off);
    const e1 = load<f32>(STEM_BUF + off + 4);
    const s0 = load<f32>(STEM_BUF + off + 8);
    const s1 = load<f32>(STEM_BUF + off + 12);

    if (val <= e0) {
      if (prevOrig > -1e8 && e0 > prevOrig) {
        const t = (val - prevOrig) / (e0 - prevOrig);
        return prevSnap + t * (s0 - prevSnap);
      }
      return s0 + (val - e0);
    }
    if (val <= e1) {
      const span = e1 - e0;
      const t = span > 1e-5 ? (val - e0) / span : 0.0;
      return s0 + t * (s1 - s0);
    }
    prevOrig = e1;
    prevSnap = s1;
  }
  if (prevOrig > -1e8) {
    return prevSnap + (val - prevOrig);
  }
  return val;
}

export function hintMapX(x: f32): f32 {
  return mapCoordRange(x, hStemCount, hStemCount + vStemCount);
}

export function hintMapY(y: f32): f32 {
  return mapCoordRange(y, 0, hStemCount);
}
