import "./abort";
import {
  CUR_FRAME_PTR,
  HEIGHT,
  MV_FIELD_PTR,
  NUM_MBS,
  PAD,
  PADDED_H,
  PADDED_W,
  PAD_FRAME_PTR,
  RESID16_PTR,
  WIDTH,
} from "./constants";
import { MeFrameStats, runUmHexagonSFrame } from "./search";

@external("umh_mem", "umh_reset_bank")
declare function umhResetBank(): void;

@external("umh_mem", "umh_upload_ref")
declare function umhUploadRef(refIdx: i32, srcPtr: usize, nbytes: i32): void;

@inline
function splitmix64(state: u64): u64 {
  const z0 = state + 0x9e3779b97f4a7c15;
  const z1 = (z0 ^ (z0 >> 30)) * 0xbf58476d1ce4e5b9;
  const z2 = (z1 ^ (z1 >> 27)) * 0x94d049bb133111eb;
  return z2 ^ (z2 >> 31);
}

@inline
function mix64(h: u64, x: u64): u64 {
  return (h ^ x) * 1099511628211;
}

/**
 * Synthesizes a realistic textured video frame at sub-pixel camera pan (panX, panY)
 * plus moving foreground blocks and subtle sensor grain.
 */
function synthesizeFrame(dstPtr: usize, panX: f32, panY: f32, spriteDx: f32, spriteDy: f32, seed: u64): void {
  let rng = seed;
  for (let y: i32 = 0; y < HEIGHT; y++) {
    for (let x: i32 = 0; x < WIDTH; x++) {
      const wx = <f32>x + panX;
      const wy = <f32>y + panY;

      // Multi-frequency background landscape / brickwork pattern
      const bg =
        <f32>110.0 +
        <f32>38.0 * Mathf.sin(wx * <f32>0.095 + wy * <f32>0.04) +
        <f32>24.0 * Mathf.cos(wy * <f32>0.13 - wx * <f32>0.03) +
        <f32>14.0 * Mathf.sin((wx + wy) * <f32>0.31);

      let lum = bg;

      // Moving foreground textured sprite (36x28) with independent motion vector
      const sx = <f32>x - (<f32>44.0 + spriteDx);
      const sy = <f32>y - (<f32>32.0 + spriteDy);
      if (sx >= 0.0 && sx < 36.0 && sy >= 0.0 && sy < 28.0) {
        const edge = sx < 2.0 || sx > 34.0 || sy < 2.0 || sy > 26.0 ? <f32>45.0 : <f32>0.0;
        lum =
          <f32>145.0 +
          edge +
          <f32>32.0 * Mathf.sin(sx * <f32>0.42) * Mathf.cos(sy * <f32>0.38);
      }

      rng = splitmix64(rng);
      const grain = <f32>(<i32>(rng & 7) - 3);
      let q = <i32>Mathf.round(lum + grain);
      if (q < 8) q = 8;
      if (q > 248) q = 248;
      store<u8>(dstPtr + <usize>(y * WIDTH + x), <u8>q);
    }
  }
}

/**
 * Edge-extends active 128x96 frame into 160x128 padded reference buffer.
 */
function padFrameForMc(srcPtr: usize, dstPadPtr: usize): void {
  for (let y: i32 = 0; y < PADDED_H; y++) {
    let sy = y - PAD;
    if (sy < 0) sy = 0;
    if (sy >= HEIGHT) sy = HEIGHT - 1;
    const srcRow = srcPtr + <usize>(sy * WIDTH);
    const dstRow = dstPadPtr + <usize>(y * PADDED_W);
    for (let x: i32 = 0; x < PADDED_W; x++) {
      let sx = x - PAD;
      if (sx < 0) sx = 0;
      if (sx >= WIDTH) sx = WIDTH - 1;
      store<u8>(dstRow + <usize>x, load<u8>(srcRow + <usize>sx));
    }
  }
}

export function benchmark(): u64 {
  umhResetBank();
  memory.fill(MV_FIELD_PTR, 0, NUM_MBS * 16);

  // Frame 0 (reference T-2) -> upload to $ref_bank REF1
  synthesizeFrame(CUR_FRAME_PTR, <f32>0.0, <f32>0.0, <f32>0.0, <f32>0.0, 0x1010202030304040);
  padFrameForMc(CUR_FRAME_PTR, PAD_FRAME_PTR);
  umhUploadRef(1, PAD_FRAME_PTR, PADDED_W * PADDED_H);

  // Frame 1 (reference T-1): camera pan (+4.5, -2.25), sprite (+7.5, +3.5) -> REF0
  synthesizeFrame(CUR_FRAME_PTR, <f32>4.5, <f32>-2.25, <f32>7.5, <f32>3.5, 0x2020303040405050);
  padFrameForMc(CUR_FRAME_PTR, PAD_FRAME_PTR);
  umhUploadRef(0, PAD_FRAME_PTR, PADDED_W * PADDED_H);

  let h: u64 = 14695981039346656037;
  const stats = new MeFrameStats();

  // Pass 1: Estimate motion of Frame 1 against Reference T-2 (refIdx=1), strict policy
  runUmHexagonSFrame(CUR_FRAME_PTR, 1, false, 18, 0, stats);

  for (let i: i32 = 0; i < NUM_MBS; i++) {
    const ptr = MV_FIELD_PTR + <usize>(i << 4);
    h = mix64(h, <u64><i64>load<i32>(ptr));
    h = mix64(h, <u64><i64>load<i32>(ptr + 4));
    h = mix64(h, <u64><i64>load<i32>(ptr + 8));
  }

  // Frame 2 (current frame T): camera pan (+9.25, -4.75), sprite (+14.25, +6.5)
  synthesizeFrame(CUR_FRAME_PTR, <f32>9.25, <f32>-4.75, <f32>14.25, <f32>6.5, 0x3030404050506060);

  // Pass 2: Estimate motion of Frame 2 against Reference T-1 (refIdx=0) with co-located MV predictor, balanced policy
  runUmHexagonSFrame(CUR_FRAME_PTR, 0, true, 16, 1, stats);

  for (let i: i32 = 0; i < NUM_MBS; i++) {
    const ptr = MV_FIELD_PTR + <usize>(i << 4);
    h = mix64(h, <u64><i64>load<i32>(ptr));
    h = mix64(h, <u64><i64>load<i32>(ptr + 4));
    h = mix64(h, <u64><i64>load<i32>(ptr + 8));
  }

  // Fold last macroblock's 16x16 residual samples into hash
  for (let i: i32 = 0; i < 256; i++) {
    h = mix64(h, <u64><i64>load<i16>(RESID16_PTR + <usize>(i << 1)));
  }

  h = mix64(h, <u64>stats.totalCost);
  h = mix64(h, <u64>stats.totalSse);
  h = mix64(h, <u64>stats.searchPoints);
  h = mix64(h, <u64>stats.earlyExits);
  h = mix64(h, <u64>stats.fullSearchDiffSum);
  return h;
}
