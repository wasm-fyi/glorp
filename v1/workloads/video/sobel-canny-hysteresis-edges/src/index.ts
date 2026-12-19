import "./abort";
import { IMG_H, IMG_PIXELS, IMG_W, gaussianBlur5x5, srcLumaPtr } from "./gaussian";
import { computeSobelGradients, gradDirPtr, gradMagPtr } from "./sobel";
import { edgeMapPtr, gStats, hysteresisTrack, nonMaximumSuppression } from "./canny";

@inline
function fnv64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 0x100000001b3;
  h ^= h >>> 33;
  h *= 0xff51afd7ed558ccd;
  h ^= h >>> 33;
  return h;
}

function runCannyPipeline(lowThresh: u32, highThresh: u32): void {
  gaussianBlur5x5(IMG_W, IMG_H);
  computeSobelGradients(IMG_W, IMG_H);
  nonMaximumSuppression(IMG_W, IMG_H);
  hysteresisTrack(IMG_W, IMG_H, lowThresh, highThresh);
}

function synthFlatFrame(val: u8): void {
  for (let i: i32 = 0; i < IMG_PIXELS; i++) {
    store<u8>(srcLumaPtr + <usize>i, val);
  }
}

function synthRectFrame(): void {
  for (let y: i32 = 0; y < IMG_H; y++) {
    for (let x: i32 = 0; x < IMG_W; x++) {
      const inside = x >= 28 && x < 96 && y >= 20 && y < 74;
      store<u8>(srcLumaPtr + <usize>(y * IMG_W + x), inside ? 224 : 24);
    }
  }
}

function synthVideoScene(scene: i32): void {
  const shiftX = (scene * 7) % 24;
  const shiftY = (scene * 5) % 16;

  for (let y: i32 = 0; y < IMG_H; y++) {
    for (let x: i32 = 0; x < IMG_W; x++) {
      // Smooth background illumination ramp
      let val: i32 = 28 + ((x + y) >> 2);

      // Ring target (two concentric circles)
      const dx = x - (42 + shiftX);
      const dy = y - (44 + shiftY);
      const r2 = dx * dx + dy * dy;
      if (r2 <= 484 && r2 >= 196) {
        val = 212;
      } else if (r2 < 100) {
        val = 236;
      }

      // Tilted diamond / polygon edge
      const px = x - 94;
      const py = y - 50;
      const manhattan = (px < 0 ? -px : px) + (py < 0 ? -py : py);
      if (manhattan <= 22) {
        val = 190 - (manhattan << 1);
      }

      // Faint sub-threshold grid lines + subtle deterministic texture
      if (y > 76 && ((x >> 3) & 1) == 0) {
        val += 36;
      }
      val += ((x * 13 + y * 29 + scene * 17) & 7) - 3;

      if (val < 0) val = 0;
      if (val > 255) val = 255;
      store<u8>(srcLumaPtr + <usize>(y * IMG_W + x), <u8>val);
    }
  }
}

function verifyKats(): u64 {
  // 1. Uniform frame must produce 0 edges
  synthFlatFrame(120);
  runCannyPipeline(40, 100);
  if (gStats.finalEdges != 0 || gStats.connectedComponents != 0) {
    return 0xDEAD0001;
  }

  // 2. Single crisp rectangle must produce 1 closed 1-pixel connected component
  synthRectFrame();
  runCannyPipeline(60, 160);
  if (gStats.connectedComponents != 1) {
    return 0xDEAD0002;
  }
  // Rectangle perimeter is 2*(68 + 54) = 244 pixels; 1-px NMS contour should be close to perimeter
  if (gStats.finalEdges < 200 || gStats.finalEdges > 300) {
    return 0xDEAD0003;
  }

  return fnv64(0xcbf29ce484222325, <u64>gStats.finalEdges);
}

export function benchmark(): u64 {
  let h = verifyKats();
  if ((h >> 32) == 0 && (h & 0xffff0000) == 0xdead0000) {
    return h;
  }

  for (let frame: i32 = 0; frame < 6; frame++) {
    synthVideoScene(frame);
    const low: u32 = 42 + <u32>(frame & 1) * 12;
    const high: u32 = 120 + <u32>(frame % 3) * 18;
    runCannyPipeline(low, high);

    h = fnv64(h, <u64>gStats.strongInitial);
    h = fnv64(h, <u64>gStats.weakInitial);
    h = fnv64(h, <u64>gStats.promotedEdges);
    h = fnv64(h, <u64>gStats.finalEdges);
    h = fnv64(h, <u64>gStats.connectedComponents);

    for (let i: i32 = 0; i < IMG_PIXELS; i += 4) {
      const e0 = <u64>load<u8>(edgeMapPtr + <usize>i);
      const e1 = <u64>load<u8>(edgeMapPtr + <usize>(i + 1));
      const e2 = <u64>load<u8>(edgeMapPtr + <usize>(i + 2));
      const e3 = <u64>load<u8>(edgeMapPtr + <usize>(i + 3));
      const m = <u64>load<u16>(gradMagPtr + <usize>(i << 1));
      const d = <u64>load<u8>(gradDirPtr + <usize>i);
      h = fnv64(h, e0 | (e1 << 8) | (e2 << 16) | (e3 << 24) | (m << 32) | (d << 48));
    }
  }

  return h;
}
