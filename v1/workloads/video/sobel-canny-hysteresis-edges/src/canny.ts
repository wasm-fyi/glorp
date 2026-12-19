import { IMG_PIXELS } from "./gaussian";
import { gradDirPtr, gradMagPtr } from "./sobel";

export const nmsPtr: usize = memory.data(IMG_PIXELS * 2);   // u16[IMG_PIXELS]
export const edgeMapPtr: usize = memory.data(IMG_PIXELS);   // u8[IMG_PIXELS]
export const edgeStackPtr: usize = memory.data(IMG_PIXELS * 4); // i32[IMG_PIXELS]

const EDGE_NONE: u8 = 0;
const EDGE_WEAK: u8 = 128;
const EDGE_STRONG: u8 = 255;

export class CannyStats {
  strongInitial: i32 = 0;
  weakInitial: i32 = 0;
  promotedEdges: i32 = 0;
  finalEdges: i32 = 0;
  connectedComponents: i32 = 0;
}

export const gStats = new CannyStats();

/**
 * Non-maximum suppression along quantized gradient direction -> nmsPtr.
 */
export function nonMaximumSuppression(w: i32, h: i32): void {
  for (let i: i32 = 0; i < w * h; i++) {
    store<u16>(nmsPtr + <usize>(i << 1), 0);
  }

  for (let y: i32 = 1; y < h - 1; y++) {
    const row = y * w;
    for (let x: i32 = 1; x < w - 1; x++) {
      const idx = row + x;
      const mag = <u32>load<u16>(gradMagPtr + <usize>(idx << 1));
      if (mag == 0) continue;

      const dir = load<u8>(gradDirPtr + <usize>idx);
      let n1: u32 = 0;
      let n2: u32 = 0;

      if (dir == 0) {
        // Horizontal gradient (E / W)
        n1 = <u32>load<u16>(gradMagPtr + <usize>((idx - 1) << 1));
        n2 = <u32>load<u16>(gradMagPtr + <usize>((idx + 1) << 1));
      } else if (dir == 1) {
        // 45 deg diagonal (NE / SW)
        n1 = <u32>load<u16>(gradMagPtr + <usize>(((y - 1) * w + (x + 1)) << 1));
        n2 = <u32>load<u16>(gradMagPtr + <usize>(((y + 1) * w + (x - 1)) << 1));
      } else if (dir == 2) {
        // Vertical gradient (N / S)
        n1 = <u32>load<u16>(gradMagPtr + <usize>(((y - 1) * w + x) << 1));
        n2 = <u32>load<u16>(gradMagPtr + <usize>(((y + 1) * w + x) << 1));
      } else {
        // 135 deg diagonal (NW / SE)
        n1 = <u32>load<u16>(gradMagPtr + <usize>(((y - 1) * w + (x - 1)) << 1));
        n2 = <u32>load<u16>(gradMagPtr + <usize>(((y + 1) * w + (x + 1)) << 1));
      }

      if (mag > n1 && mag >= n2) {
        store<u16>(nmsPtr + <usize>(idx << 1), <u16>mag);
      }
    }
  }
}

/**
 * Dual-thresholding and iterative 8-connected edge-link stack hysteresis tracking.
 */
export function hysteresisTrack(w: i32, h: i32, lowThresh: u32, highThresh: u32): void {
  gStats.strongInitial = 0;
  gStats.weakInitial = 0;
  gStats.promotedEdges = 0;
  gStats.finalEdges = 0;
  gStats.connectedComponents = 0;

  let sp: i32 = 0;
  const total = w * h;

  for (let idx: i32 = 0; idx < total; idx++) {
    const mag = <u32>load<u16>(nmsPtr + <usize>(idx << 1));
    if (mag >= highThresh) {
      store<u8>(edgeMapPtr + <usize>idx, EDGE_STRONG);
      store<i32>(edgeStackPtr + <usize>(sp << 2), idx);
      sp++;
      gStats.strongInitial++;
    } else if (mag >= lowThresh) {
      store<u8>(edgeMapPtr + <usize>idx, EDGE_WEAK);
      gStats.weakInitial++;
    } else {
      store<u8>(edgeMapPtr + <usize>idx, EDGE_NONE);
    }
  }

  // Iterative DFS linking weak edges connected to any strong edge
  while (sp > 0) {
    sp--;
    const idx = load<i32>(edgeStackPtr + <usize>(sp << 2));
    const cx = idx % w;
    const cy = idx / w;

    for (let dy: i32 = -1; dy <= 1; dy++) {
      const ny = cy + dy;
      if (ny < 0 || ny >= h) continue;
      for (let dx: i32 = -1; dx <= 1; dx++) {
        if (dx == 0 && dy == 0) continue;
        const nx = cx + dx;
        if (nx < 0 || nx >= w) continue;
        const nIdx = ny * w + nx;
        if (load<u8>(edgeMapPtr + <usize>nIdx) == EDGE_WEAK) {
          store<u8>(edgeMapPtr + <usize>nIdx, EDGE_STRONG);
          store<i32>(edgeStackPtr + <usize>(sp << 2), nIdx);
          sp++;
          gStats.promotedEdges++;
        }
      }
    }
  }

  // Suppress unlinked weak edges and count final strong edges
  for (let idx: i32 = 0; idx < total; idx++) {
    const v = load<u8>(edgeMapPtr + <usize>idx);
    if (v == EDGE_STRONG) {
      gStats.finalEdges++;
    } else if (v != EDGE_NONE) {
      store<u8>(edgeMapPtr + <usize>idx, EDGE_NONE);
    }
  }

  // Count 8-connected components in the final edge map using edgeStackPtr (reuse stack + visited bit in edgeMap)
  for (let idx: i32 = 0; idx < total; idx++) {
    if (load<u8>(edgeMapPtr + <usize>idx) != EDGE_STRONG) continue;
    gStats.connectedComponents++;
    store<u8>(edgeMapPtr + <usize>idx, 254); // visited strong marker
    sp = 0;
    store<i32>(edgeStackPtr + <usize>(sp << 2), idx);
    sp++;

    while (sp > 0) {
      sp--;
      const cur = load<i32>(edgeStackPtr + <usize>(sp << 2));
      const cx = cur % w;
      const cy = cur / w;
      for (let dy: i32 = -1; dy <= 1; dy++) {
        const ny = cy + dy;
        if (ny < 0 || ny >= h) continue;
        for (let dx: i32 = -1; dx <= 1; dx++) {
          if (dx == 0 && dy == 0) continue;
          const nx = cx + dx;
          if (nx < 0 || nx >= w) continue;
          const nIdx = ny * w + nx;
          if (load<u8>(edgeMapPtr + <usize>nIdx) == EDGE_STRONG) {
            store<u8>(edgeMapPtr + <usize>nIdx, 254);
            store<i32>(edgeStackPtr + <usize>(sp << 2), nIdx);
            sp++;
          }
        }
      }
    }
  }

  // Restore visited markers back to 255
  for (let idx: i32 = 0; idx < total; idx++) {
    if (load<u8>(edgeMapPtr + <usize>idx) == 254) {
      store<u8>(edgeMapPtr + <usize>idx, EDGE_STRONG);
    }
  }
}
