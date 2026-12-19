import {
  WIDTH, HEIGHT, SUB_SCALE, SUB_HEIGHT, MAX_EDGES,
  getBucketHead, getEdgeDx, getEdgeLastY, getEdgeNext, getEdgeWinding, getEdgeX,
  setEdgeNext, setEdgeX
} from "./edge";
import { blendSpanSimd } from "./blend";

export const FILL_NONZERO: i32 = 0;
export const FILL_EVENODD: i32 = 1;

const ACTIVE_BUF: usize = memory.data(MAX_EDGES * 4);
const COV_ROW: usize = memory.data(WIDTH);
const ALPHA_ROW: usize = memory.data(WIDTH);

export function rasterizeSuperSampled(
  fillRule: i32,
  r: u8,
  g: u8,
  b: u8,
  a: u8,
  blendMode: i32
): void {
  let activeLen: i32 = 0;
  const maxSubX: i32 = WIDTH * SUB_SCALE;

  for (let y: i32 = 0; y < HEIGHT; y++) {
    memory.fill(COV_ROW, 0, <usize>WIDTH);
    let anyCov = false;

    for (let sub: i32 = 0; sub < SUB_SCALE; sub++) {
      const sy = (y << 2) + sub;
      // Insert new edges starting at sy
      let e = getBucketHead(sy);
      while (e >= 0) {
        const nxt = getEdgeNext(e);
        if (activeLen < MAX_EDGES) {
          store<i32>(ACTIVE_BUF + (<usize>activeLen << 2), e);
          activeLen++;
        }
        e = nxt;
      }

      if (activeLen == 0) continue;

      // Insertion sort active edges by current x (near-sorted across scanlines)
      for (let i: i32 = 1; i < activeLen; i++) {
        const keyEdge = load<i32>(ACTIVE_BUF + (<usize>i << 2));
        const keyX = getEdgeX(keyEdge);
        let j = i - 1;
        while (j >= 0) {
          const prevEdge = load<i32>(ACTIVE_BUF + (<usize>j << 2));
          if (getEdgeX(prevEdge) <= keyX) break;
          store<i32>(ACTIVE_BUF + (<usize>(j + 1) << 2), prevEdge);
          j--;
        }
        store<i32>(ACTIVE_BUF + (<usize>(j + 1) << 2), keyEdge);
      }

      // Walk active edges and accumulate 4-subpixel runs per pixel column
      let winding: i32 = 0;
      let startSubX: i32 = 0;
      let wasInside = false;

      for (let i: i32 = 0; i < activeLen; i++) {
        const edgeIdx = load<i32>(ACTIVE_BUF + (<usize>i << 2));
        const xFixed = getEdgeX(edgeIdx);
        const sx = (xFixed + 32768) >> 16; // rounded subpixel X in [0..WIDTH*4]
        const clampedX = sx < 0 ? 0 : (sx > maxSubX ? maxSubX : sx);

        if (wasInside && clampedX > startSubX) {
          anyCov = true;
          let p = startSubX;
          while (p < clampedX) {
            const px = p >> 2;
            const nextBound = (px + 1) << 2;
            const endRun = clampedX < nextBound ? clampedX : nextBound;
            const hits = <u8>(endRun - p);
            const cur = load<u8>(COV_ROW + <usize>px);
            store<u8>(COV_ROW + <usize>px, cur + hits);
            p = endRun;
          }
        }

        winding += getEdgeWinding(edgeIdx);
        const nowInside = fillRule == FILL_NONZERO ? (winding != 0) : ((winding & 1) != 0);
        if (nowInside) {
          startSubX = clampedX;
        }
        wasInside = nowInside;
      }

      // Advance active edges and prune finished edges
      let writeIdx: i32 = 0;
      for (let i: i32 = 0; i < activeLen; i++) {
        const edgeIdx = load<i32>(ACTIVE_BUF + (<usize>i << 2));
        if (getEdgeLastY(edgeIdx) > sy) {
          setEdgeX(edgeIdx, getEdgeX(edgeIdx) + getEdgeDx(edgeIdx));
          store<i32>(ACTIVE_BUF + (<usize>writeIdx << 2), edgeIdx);
          writeIdx++;
        }
      }
      activeLen = writeIdx;
    }

    if (anyCov) {
      // Convert 0..16 subpixel hits to 0..255 alpha via (cov * 255 + 8) >> 4
      const c255 = i16x8.splat(255);
      const c8 = i16x8.splat(8);
      for (let x: i32 = 0; x < WIDTH; x += 8) {
        const cBytes = v128.load64_zero(COV_ROW + <usize>x);
        const c16 = i16x8.extend_low_i8x16_u(cBytes);
        const scaled = i16x8.shr_u(i16x8.add(i16x8.mul(c16, c255), c8), 4);
        const packed = i8x16.narrow_i16x8_u(scaled, scaled);
        v128.store64_lane(ALPHA_ROW + <usize>x, packed, 0);
      }
      blendSpanSimd(y, ALPHA_ROW, r, g, b, a, blendMode);
    }
  }
}
