// Light-space shadow map rasterizer and 2-moment (z, z^2 + slope variance bias) generator.

export const SM_RES: i32 = 256;
export const SM_TEXELS: i32 = SM_RES * SM_RES; // 65536

// Static buffers: raw depth, moment 1 (E[z]), moment 2 (E[z^2]), scratch buffers, and shaded output
export const DEPTH_PTR: usize = memory.data(65536 * 4);
export const M1_PTR: usize = memory.data(65536 * 4);
export const M2_PTR: usize = memory.data(65536 * 4);
export const TMP_M1_PTR: usize = memory.data(65536 * 4);
export const TMP_M2_PTR: usize = memory.data(65536 * 4);
export const RECEIVER_Z_PTR: usize = memory.data(65536 * 4);
export const SHADOW_VIS_PTR: usize = memory.data(65536 * 4);
export const SHADED_RGBA_PTR: usize = memory.data(65536 * 4);

export function clearDepthBuffer(farZ: f32): void {
  const farVec = f32x4.splat(farZ);
  const totalBytes: usize = <usize>SM_TEXELS * 4;
  for (let off: usize = 0; off < totalBytes; off += 16) {
    v128.store(DEPTH_PTR + off, farVec);
  }
}

export function rasterizeShadowBox(
  minX: i32, minY: i32, maxX: i32, maxY: i32,
  zTop: f32, slopeX: f32, slopeY: f32
): void {
  const x0 = max<i32>(0, minX);
  const y0 = max<i32>(0, minY);
  const x1 = min<i32>(SM_RES - 1, maxX);
  const y1 = min<i32>(SM_RES - 1, maxY);
  const cx: f32 = <f32>0.5 * <f32>(minX + maxX);
  const cy: f32 = <f32>0.5 * <f32>(minY + maxY);

  for (let y: i32 = y0; y <= y1; y++) {
    const dy: f32 = <f32>y - cy;
    const rowBase: usize = <usize>y * <usize>SM_RES;
    for (let x: i32 = x0; x <= x1; x++) {
      const dx: f32 = <f32>x - cx;
      const z: f32 = Mathf.min(Mathf.max(zTop + dx * slopeX + dy * slopeY, <f32>0.02), <f32>0.99);
      const ptr = DEPTH_PTR + (rowBase + <usize>x) * 4;
      if (z < load<f32>(ptr)) {
        store<f32>(ptr, z);
      }
    }
  }
}

export function rasterizeShadowSphere(
  cx: f32, cy: f32, radius: f32, zCenter: f32, zScale: f32
): void {
  const x0 = max<i32>(0, <i32>Mathf.floor(cx - radius));
  const y0 = max<i32>(0, <i32>Mathf.floor(cy - radius));
  const x1 = min<i32>(SM_RES - 1, <i32>Mathf.ceil(cx + radius));
  const y1 = min<i32>(SM_RES - 1, <i32>Mathf.ceil(cy + radius));
  const r2 = radius * radius;

  for (let y: i32 = y0; y <= y1; y++) {
    const dy = <f32>y + 0.5 - cy;
    const dy2 = dy * dy;
    const rowBase: usize = <usize>y * <usize>SM_RES;
    for (let x: i32 = x0; x <= x1; x++) {
      const dx = <f32>x + 0.5 - cx;
      const d2 = dx * dx + dy2;
      if (d2 <= r2) {
        const h = Mathf.sqrt(r2 - d2) / radius;
        const z: f32 = Mathf.min(Mathf.max(zCenter - h * zScale, <f32>0.02), <f32>0.99);
        const ptr = DEPTH_PTR + (rowBase + <usize>x) * 4;
        if (z < load<f32>(ptr)) {
          store<f32>(ptr, z);
        }
      }
    }
  }
}

export function rasterizeShadowArch(
  cx: f32, cy: f32, outerR: f32, innerR: f32, zFront: f32
): void {
  const x0 = max<i32>(0, <i32>Mathf.floor(cx - outerR));
  const y0 = max<i32>(0, <i32>Mathf.floor(cy - outerR));
  const x1 = min<i32>(SM_RES - 1, <i32>Mathf.ceil(cx + outerR));
  const y1 = min<i32>(SM_RES - 1, <i32>Mathf.ceil(cy + outerR));
  const rOut2 = outerR * outerR;
  const rIn2 = innerR * innerR;

  for (let y: i32 = y0; y <= y1; y++) {
    const dy = <f32>y + 0.5 - cy;
    const rowBase: usize = <usize>y * <usize>SM_RES;
    for (let x: i32 = x0; x <= x1; x++) {
      const dx = <f32>x + 0.5 - cx;
      const d2 = dx * dx + dy * dy;
      if (d2 <= rOut2 && d2 >= rIn2) {
        const z = zFront + 0.03 * (dx / outerR);
        const ptr = DEPTH_PTR + (rowBase + <usize>x) * 4;
        if (z < load<f32>(ptr)) {
          store<f32>(ptr, z);
        }
      }
    }
  }
}

// Compute 2-moment buffer (M1 = z, M2 = z^2 + 0.25*(dz/dx^2 + dz/dy^2)) with Donnelly-Lauritzen slope bias.
export function buildMomentsFromDepth(): void {
  const quarter = f32x4.splat(0.25);
  const maxSlopeBias = f32x4.splat(0.0004);

  for (let y: i32 = 0; y < SM_RES; y++) {
    const ym = y > 0 ? y - 1 : 0;
    const yp = y < SM_RES - 1 ? y + 1 : SM_RES - 1;
    const rowOff: usize = <usize>y * <usize>SM_RES;
    const rowMOff: usize = <usize>ym * <usize>SM_RES;
    const rowPOff: usize = <usize>yp * <usize>SM_RES;

    // Interior vectorized in groups of 4 texels
    for (let x: i32 = 4; x < SM_RES - 4; x += 4) {
      const off = (rowOff + <usize>x) * 4;
      const z = v128.load(DEPTH_PTR + off);
      const zx0 = v128.load(DEPTH_PTR + off - 4);
      const zx1 = v128.load(DEPTH_PTR + off + 4);
      const zy0 = v128.load(DEPTH_PTR + (rowMOff + <usize>x) * 4);
      const zy1 = v128.load(DEPTH_PTR + (rowPOff + <usize>x) * 4);

      const dzdx = f32x4.mul(f32x4.sub(zx1, zx0), f32x4.splat(0.5));
      const dzdy = f32x4.mul(f32x4.sub(zy1, zy0), f32x4.splat(0.5));
      const slopeBias = f32x4.min(
        f32x4.mul(quarter, f32x4.add(f32x4.mul(dzdx, dzdx), f32x4.mul(dzdy, dzdy))),
        maxSlopeBias
      );

      v128.store(M1_PTR + off, z);
      v128.store(M2_PTR + off, f32x4.add(f32x4.mul(z, z), slopeBias));
    }

    // Left and right 4-texel borders
    for (let b: i32 = 0; b < 2; b++) {
      const xStart = b == 0 ? 0 : SM_RES - 4;
      for (let k: i32 = 0; k < 4; k++) {
        const x = xStart + k;
        const off = (rowOff + <usize>x) * 4;
        const z = load<f32>(DEPTH_PTR + off);
        store<f32>(M1_PTR + off, z);
        store<f32>(M2_PTR + off, z * z);
      }
    }
  }
}

export function renderBlockerScene(lightPhase: f32): void {
  clearDepthBuffer(0.95);

  const shiftX: i32 = <i32>Mathf.round(Mathf.sin(lightPhase) * 14.0);
  const shiftY: i32 = <i32>Mathf.round(Mathf.cos(lightPhase) * 10.0);

  // Twin monolithic shadow-casting pillars
  rasterizeShadowBox(42 + shiftX, 40 + shiftY, 68 + shiftX, 130 + shiftY, 0.34, 0.0012, -0.0005);
  rasterizeShadowBox(172 + shiftX, 48 + shiftY, 198 + shiftX, 146 + shiftY, 0.38, -0.0010, 0.0006);

  // Crossbeam lintel connecting pillars
  rasterizeShadowBox(36 + shiftX, 42 + shiftY, 204 + shiftX, 62 + shiftY, 0.28, 0.0004, 0.0008);

  // Central ring arch and floating spheres casting curved soft penumbras
  rasterizeShadowArch(122.0 + <f32>shiftX * 0.7, 118.0 + <f32>shiftY * 0.7, 36.0, 21.0, 0.32);
  rasterizeShadowSphere(84.0 - <f32>shiftX * 0.5, 182.0 + <f32>shiftY * 0.5, 24.0, 0.44, 0.14);
  rasterizeShadowSphere(164.0 - <f32>shiftX * 0.3, 188.0 - <f32>shiftY * 0.4, 20.0, 0.48, 0.12);

  // Small elevated crate
  rasterizeShadowBox(108 - shiftX, 155 + shiftY, 136 - shiftX, 180 + shiftY, 0.52, 0.0015, 0.0010);

  buildMomentsFromDepth();
}
