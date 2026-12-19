// Larrabee-style 64x64 tile-binned software rasterizer evaluating 4x4 pixel stamps via SIMD128.

export const FB_WIDTH: i32 = 256;
export const FB_HEIGHT: i32 = 256;
export const TILE_SIZE: i32 = 64;
export const TILES_X: i32 = FB_WIDTH / TILE_SIZE;  // 4
export const TILES_Y: i32 = FB_HEIGHT / TILE_SIZE; // 4
export const NUM_TILES: i32 = TILES_X * TILES_Y;   // 16
export const MAX_TRIS: i32 = 2048;
export const MAX_TILE_BIN_TRIS: i32 = 1024;

// Framebuffer RGBA8 (256 * 256 * 4 = 262144 bytes) + 1/z Depth Buffer (256 * 256 * 4 = 262144 bytes)
export const COLOR_BUF_PTR: usize = memory.data(256 * 256 * 4);
export const DEPTH_BUF_PTR: usize = memory.data(256 * 256 * 4);

// Prepared screen-space triangle buffer: 28 f32/i32 fields = 112 bytes per triangle
// Layout (byte offsets):
//  0: minX (i32),  4: minY (i32),  8: maxX (i32), 12: maxY (i32)
// 16: a0 (f32), 20: b0 (f32), 24: c0 (f32)
// 28: a1 (f32), 32: b1 (f32), 36: c1 (f32)
// 40: a2 (f32), 44: b2 (f32), 48: c2 (f32)
// 52: invArea (f32)
// 56: z0 (f32), 60: z1 (f32), 64: z2 (f32)
// 68: r0 (f32), 72: g0 (f32), 76: b0c (f32)
// 80: r1 (f32), 84: g1 (f32), 88: b1c (f32)
// 92: r2 (f32), 96: g2 (f32), 100: b2c (f32)
const TRI_STRIDE: usize = 104;
const TRI_BUF_PTR: usize = memory.data(2048 * 104);

// 64x64 Tile bin queues: [NUM_TILES][MAX_TILE_BIN_TRIS] u16 indices + counts
const TILE_BINS_PTR: usize = memory.data(16 * 1024 * 2);
const TILE_COUNTS_PTR: usize = memory.data(16 * 4);

let gTriCount: i32 = 0;
export let gStampsTested: u64 = 0;
export let gPixelsShaded: u64 = 0;
export let gTrivialRejects: u64 = 0;
export let gTrivialAccepts: u64 = 0;

export function clearRasterizer(clearR: u8, clearG: u8, clearB: u8): void {
  const clearColor: u32 =
    (<u32>0xff << 24) | (<u32>clearB << 16) | (<u32>clearG << 8) | <u32>clearR;
  const colorVec = i32x4.splat(<i32>clearColor);
  const zeroVec = f32x4.splat(0.0);

  const totalBytes: usize = <usize>(FB_WIDTH * FB_HEIGHT) * 4;
  for (let off: usize = 0; off < totalBytes; off += 16) {
    v128.store(COLOR_BUF_PTR + off, colorVec);
    v128.store(DEPTH_BUF_PTR + off, zeroVec);
  }

  memory.fill(TILE_COUNTS_PTR, 0, <usize>NUM_TILES * 4);
  gTriCount = 0;
  gStampsTested = 0;
  gPixelsShaded = 0;
  gTrivialRejects = 0;
  gTrivialAccepts = 0;
}

@inline
function orient2d(ax: f32, ay: f32, bx: f32, by: f32, cx: f32, cy: f32): f32 {
  return (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
}

// Setup triangle edge equations and screen-space bounds; returns true if front-facing and non-empty.
export function setupTriangle(
  x0: f32, y0: f32, z0: f32, r0: f32, g0: f32, b0c: f32,
  x1: f32, y1: f32, z1: f32, r1: f32, g1: f32, b1c: f32,
  x2: f32, y2: f32, z2: f32, r2: f32, g2: f32, b2c: f32
): bool {
  if (gTriCount >= MAX_TRIS) return false;

  // Signed area * 2 (screen-space Y down; positive area = CW in screen space, CCW in clip)
  let area2 = orient2d(x0, y0, x1, y1, x2, y2);
  if (area2 <= 1e-4) {
    return false; // Backface culled or degenerate
  }

  const minXf = Mathf.min(x0, Mathf.min(x1, x2));
  const minYf = Mathf.min(y0, Mathf.min(y1, y2));
  const maxXf = Mathf.max(x0, Mathf.max(x1, x2));
  const maxYf = Mathf.max(y0, Mathf.max(y1, y2));

  let minX = <i32>Mathf.floor(minXf);
  let minY = <i32>Mathf.floor(minYf);
  let maxX = <i32>Mathf.ceil(maxXf);
  let maxY = <i32>Mathf.ceil(maxYf);

  if (minX < 0) minX = 0;
  if (minY < 0) minY = 0;
  if (maxX >= FB_WIDTH) maxX = FB_WIDTH - 1;
  if (maxY >= FB_HEIGHT) maxY = FB_HEIGHT - 1;
  if (minX > maxX || minY > maxY) return false;

  // Edge equations E_i(x, y) = a_i * x + b_i * y + c_i >= 0 inside triangle
  // Edge 0 opposite vertex 0 is (v1 -> v2)
  const a0 = y1 - y2;
  const b0 = x2 - x1;
  const c0 = x1 * y2 - x2 * y1;

  // Edge 1 opposite vertex 1 is (v2 -> v0)
  const a1 = y2 - y0;
  const b1 = x0 - x2;
  const c1 = x2 * y0 - x0 * y2;

  // Edge 2 opposite vertex 2 is (v0 -> v1)
  const a2 = y0 - y1;
  const b2 = x1 - x0;
  const c2 = x0 * y1 - x1 * y0;

  const p = TRI_BUF_PTR + <usize>gTriCount * TRI_STRIDE;
  store<i32>(p + 0, minX);
  store<i32>(p + 4, minY);
  store<i32>(p + 8, maxX);
  store<i32>(p + 12, maxY);

  store<f32>(p + 16, a0); store<f32>(p + 20, b0); store<f32>(p + 24, c0);
  store<f32>(p + 28, a1); store<f32>(p + 32, b1); store<f32>(p + 36, c1);
  store<f32>(p + 40, a2); store<f32>(p + 44, b2); store<f32>(p + 48, c2);
  store<f32>(p + 52, 1.0 / area2);

  store<f32>(p + 56, z0); store<f32>(p + 60, z1); store<f32>(p + 64, z2);
  store<f32>(p + 68, r0); store<f32>(p + 72, g0); store<f32>(p + 76, b0c);
  store<f32>(p + 80, r1); store<f32>(p + 84, g1); store<f32>(p + 88, b1c);
  store<f32>(p + 92, r2); store<f32>(p + 96, g2); store<f32>(p + 100, b2c);

  gTriCount++;
  return true;
}

@inline
function edgeMaxInTile(
  a: f32, b: f32, c: f32,
  tx0: f32, ty0: f32, tx1: f32, ty1: f32
): f32 {
  const rx = a >= 0.0 ? tx1 : tx0;
  const ry = b >= 0.0 ? ty1 : ty0;
  return a * rx + b * ry + c;
}

@inline
function edgeMinInTile(
  a: f32, b: f32, c: f32,
  tx0: f32, ty0: f32, tx1: f32, ty1: f32
): f32 {
  const rx = a >= 0.0 ? tx0 : tx1;
  const ry = b >= 0.0 ? ty0 : ty1;
  return a * rx + b * ry + c;
}

// Bin all triangles into overlapping 64x64 tile queues with trivial-reject / trivial-accept tests.
export function binTrianglesToTiles(): void {
  for (let ti: i32 = 0; ti < gTriCount; ti++) {
    const p = TRI_BUF_PTR + <usize>ti * TRI_STRIDE;
    const minX = load<i32>(p + 0);
    const minY = load<i32>(p + 4);
    const maxX = load<i32>(p + 8);
    const maxY = load<i32>(p + 12);

    const a0 = load<f32>(p + 16), b0 = load<f32>(p + 20), c0 = load<f32>(p + 24);
    const a1 = load<f32>(p + 28), b1 = load<f32>(p + 32), c1 = load<f32>(p + 36);
    const a2 = load<f32>(p + 40), b2 = load<f32>(p + 44), c2 = load<f32>(p + 48);

    const txStart = minX >> 6;
    const tyStart = minY >> 6;
    const txEnd = maxX >> 6;
    const tyEnd = maxY >> 6;

    for (let ty: i32 = tyStart; ty <= tyEnd; ty++) {
      const tileY0: f32 = <f32>(ty * TILE_SIZE) + 0.5;
      const tileY1: f32 = <f32>((ty + 1) * TILE_SIZE) - 0.5;
      for (let tx: i32 = txStart; tx <= txEnd; tx++) {
        const tileX0: f32 = <f32>(tx * TILE_SIZE) + 0.5;
        const tileX1: f32 = <f32>((tx + 1) * TILE_SIZE) - 0.5;

        // Trivial reject test against 64x64 tile box
        if (
          edgeMaxInTile(a0, b0, c0, tileX0, tileY0, tileX1, tileY1) < 0.0 ||
          edgeMaxInTile(a1, b1, c1, tileX0, tileY0, tileX1, tileY1) < 0.0 ||
          edgeMaxInTile(a2, b2, c2, tileX0, tileY0, tileX1, tileY1) < 0.0
        ) {
          gTrivialRejects++;
          continue;
        }

        // Track trivial accepts (all 4 corners inside all 3 edges)
        if (
          edgeMinInTile(a0, b0, c0, tileX0, tileY0, tileX1, tileY1) >= 0.0 &&
          edgeMinInTile(a1, b1, c1, tileX0, tileY0, tileX1, tileY1) >= 0.0 &&
          edgeMinInTile(a2, b2, c2, tileX0, tileY0, tileX1, tileY1) >= 0.0
        ) {
          gTrivialAccepts++;
        }

        const tileIdx = ty * TILES_X + tx;
        const cntPtr = TILE_COUNTS_PTR + <usize>tileIdx * 4;
        const cnt = load<i32>(cntPtr);
        if (cnt < MAX_TILE_BIN_TRIS) {
          const binOff = (<usize>tileIdx * <usize>MAX_TILE_BIN_TRIS + <usize>cnt) * 2;
          store<u16>(TILE_BINS_PTR + binOff, <u16>ti);
          store<i32>(cntPtr, cnt + 1);
        }
      }
    }
  }
}

// Evaluate 4x4 pixel stamps inside each 64x64 tile bin using SIMD128 edge equations and 1/z depth test.
export function rasterizeAllTilesSimd(): void {
  const zeroF = f32x4.splat(0.0);
  const oneF = f32x4.splat(1.0);
  const max255 = f32x4.splat(255.0);
  const alphaMask = i32x4.splat(<i32>0xff000000);
  const laneOffsets = f32x4(0.0, 1.0, 2.0, 3.0);

  for (let ty: i32 = 0; ty < TILES_Y; ty++) {
    const tileMinY = ty * TILE_SIZE;
    const tileMaxY = tileMinY + TILE_SIZE - 1;

    for (let tx: i32 = 0; tx < TILES_X; tx++) {
      const tileMinX = tx * TILE_SIZE;
      const tileMaxX = tileMinX + TILE_SIZE - 1;
      const tileIdx = ty * TILES_X + tx;
      const binCount = load<i32>(TILE_COUNTS_PTR + <usize>tileIdx * 4);
      const binBase = TILE_BINS_PTR + <usize>tileIdx * <usize>MAX_TILE_BIN_TRIS * 2;

      for (let bi: i32 = 0; bi < binCount; bi++) {
        const triIdx = <i32>load<u16>(binBase + <usize>bi * 2);
        const p = TRI_BUF_PTR + <usize>triIdx * TRI_STRIDE;

        let minX = load<i32>(p + 0);
        let minY = load<i32>(p + 4);
        let maxX = load<i32>(p + 8);
        let maxY = load<i32>(p + 12);

        if (minX < tileMinX) minX = tileMinX;
        if (minY < tileMinY) minY = tileMinY;
        if (maxX > tileMaxX) maxX = tileMaxX;
        if (maxY > tileMaxY) maxY = tileMaxY;

        // Align bounding box to 4x4 stamp grid
        const stampStartX = minX & ~3;
        const stampStartY = minY & ~3;
        const stampEndX = maxX & ~3;
        const stampEndY = maxY & ~3;

        const a0 = load<f32>(p + 16), b0 = load<f32>(p + 20), c0 = load<f32>(p + 24);
        const a1 = load<f32>(p + 28), b1 = load<f32>(p + 32), c1 = load<f32>(p + 36);
        const a2 = load<f32>(p + 40), b2 = load<f32>(p + 44), c2 = load<f32>(p + 48);
        const invAreaV = f32x4.splat(load<f32>(p + 52));

        const z0v = f32x4.splat(load<f32>(p + 56));
        const z1v = f32x4.splat(load<f32>(p + 60));
        const z2v = f32x4.splat(load<f32>(p + 64));

        const r0v = f32x4.splat(load<f32>(p + 68));
        const g0v = f32x4.splat(load<f32>(p + 72));
        const b0v = f32x4.splat(load<f32>(p + 76));
        const r1v = f32x4.splat(load<f32>(p + 80));
        const g1v = f32x4.splat(load<f32>(p + 84));
        const b1v = f32x4.splat(load<f32>(p + 88));
        const r2v = f32x4.splat(load<f32>(p + 92));
        const g2v = f32x4.splat(load<f32>(p + 96));
        const b2v = f32x4.splat(load<f32>(p + 100));

        const a0v = f32x4.mul(f32x4.splat(a0), laneOffsets);
        const a1v = f32x4.mul(f32x4.splat(a1), laneOffsets);
        const a2v = f32x4.mul(f32x4.splat(a2), laneOffsets);

        const b0vStep = f32x4.splat(b0);
        const b1vStep = f32x4.splat(b1);
        const b2vStep = f32x4.splat(b2);

        const stepX0 = a0 * 4.0;
        const stepX1 = a1 * 4.0;
        const stepX2 = a2 * 4.0;

        for (let sy: i32 = stampStartY; sy <= stampEndY; sy += 4) {
          const py: f32 = <f32>sy + 0.5;
          const px0: f32 = <f32>stampStartX + 0.5;

          let e0Base = f32x4.add(f32x4.splat(a0 * px0 + b0 * py + c0), a0v);
          let e1Base = f32x4.add(f32x4.splat(a1 * px0 + b1 * py + c1), a1v);
          let e2Base = f32x4.add(f32x4.splat(a2 * px0 + b2 * py + c2), a2v);

          const stepX0v = f32x4.splat(stepX0);
          const stepX1v = f32x4.splat(stepX1);
          const stepX2v = f32x4.splat(stepX2);

          for (let sx: i32 = stampStartX; sx <= stampEndX; sx += 4) {
            gStampsTested++;

            // Evaluate the 4x4 stamp (4 rows of 4 horizontal pixel lanes)
            let e0 = e0Base;
            let e1 = e1Base;
            let e2 = e2Base;

            let rowByteOff: usize = (<usize>sy * <usize>FB_WIDTH + <usize>sx) * 4;
            const rowStrideBytes: usize = <usize>FB_WIDTH * 4;

            for (let ry: i32 = 0; ry < 4; ry++) {
              const inside = v128.and(
                v128.and(f32x4.ge(e0, zeroF), f32x4.ge(e1, zeroF)),
                f32x4.ge(e2, zeroF)
              );

              if (v128.any_true(inside)) {
                const w0 = f32x4.mul(e0, invAreaV);
                const w1 = f32x4.mul(e1, invAreaV);
                const w2 = f32x4.sub(oneF, f32x4.add(w0, w1));

                const invZ = f32x4.add(
                  f32x4.add(f32x4.mul(w0, z0v), f32x4.mul(w1, z1v)),
                  f32x4.mul(w2, z2v)
                );

                const oldZ = v128.load(DEPTH_BUF_PTR + rowByteOff);
                const zPass = f32x4.gt(invZ, oldZ);
                const writeMask = v128.and(inside, zPass);

                const maskBits = i32x4.bitmask(writeMask);
                if (maskBits != 0) {
                  gPixelsShaded += <u64>popcnt<u32>(<u32>maskBits);

                  // Update 1/z depth buffer conditionally via v128.bitselect
                  v128.store(DEPTH_BUF_PTR + rowByteOff, v128.bitselect(invZ, oldZ, writeMask));

                  // Interpolate RGB channels and pack RGBA8 via trunc_sat_f32x4_u
                  let rf = f32x4.add(f32x4.add(f32x4.mul(w0, r0v), f32x4.mul(w1, r1v)), f32x4.mul(w2, r2v));
                  let gf = f32x4.add(f32x4.add(f32x4.mul(w0, g0v), f32x4.mul(w1, g1v)), f32x4.mul(w2, g2v));
                  let bf = f32x4.add(f32x4.add(f32x4.mul(w0, b0v), f32x4.mul(w1, b1v)), f32x4.mul(w2, b2v));

                  rf = f32x4.min(f32x4.max(rf, zeroF), max255);
                  gf = f32x4.min(f32x4.max(gf, zeroF), max255);
                  bf = f32x4.min(f32x4.max(bf, zeroF), max255);

                  const ri = i32x4.trunc_sat_f32x4_u(rf);
                  const gi = i32x4.shl(i32x4.trunc_sat_f32x4_u(gf), 8);
                  const bi = i32x4.shl(i32x4.trunc_sat_f32x4_u(bf), 16);
                  const packed = v128.or(alphaMask, v128.or(ri, v128.or(gi, bi)));

                  const oldCol = v128.load(COLOR_BUF_PTR + rowByteOff);
                  v128.store(COLOR_BUF_PTR + rowByteOff, v128.bitselect(packed, oldCol, writeMask));
                }
              }

              e0 = f32x4.add(e0, b0vStep);
              e1 = f32x4.add(e1, b1vStep);
              e2 = f32x4.add(e2, b2vStep);
              rowByteOff += rowStrideBytes;
            }

            e0Base = f32x4.add(e0Base, stepX0v);
            e1Base = f32x4.add(e1Base, stepX1v);
            e2Base = f32x4.add(e2Base, stepX2v);
          }
        }
      }
    }
  }
}

export function getTriCount(): i32 {
  return gTriCount;
}
