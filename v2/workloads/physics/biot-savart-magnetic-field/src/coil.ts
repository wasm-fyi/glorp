export const MAX_SEGS: i32 = 512;
export const SEG_STRIDE_BYTES: usize = <usize>MAX_SEGS * 4;

// SoA segment buffers (each 512 f32s = 2048 bytes, 16-byte aligned by memory.data)
export const SEG_AX: usize = memory.data(2048);
export const SEG_AY: usize = memory.data(2048);
export const SEG_AZ: usize = memory.data(2048);
export const SEG_BX: usize = memory.data(2048);
export const SEG_BY: usize = memory.data(2048);
export const SEG_BZ: usize = memory.data(2048);
export const SEG_LX: usize = memory.data(2048);
export const SEG_LY: usize = memory.data(2048);
export const SEG_LZ: usize = memory.data(2048);
export const SEG_CUR: usize = memory.data(2048); // mu0 * I / (4*pi) pre-scaled

export const DIPOLE_COUNT: i32 = 16;
export const DIPOLE_BUF: usize = memory.data(16 * 8 * 4); // px,py,pz,mx,my,mz,pad,pad

@inline
function setSeg(
  idx: i32,
  ax: f32, ay: f32, az: f32,
  bx: f32, by: f32, bz: f32,
  currentAmps: f32
): void {
  const off: usize = <usize>idx << 2;
  store<f32>(SEG_AX + off, ax);
  store<f32>(SEG_AY + off, ay);
  store<f32>(SEG_AZ + off, az);
  store<f32>(SEG_BX + off, bx);
  store<f32>(SEG_BY + off, by);
  store<f32>(SEG_BZ + off, bz);
  store<f32>(SEG_LX + off, bx - ax);
  store<f32>(SEG_LY + off, by - ay);
  store<f32>(SEG_LZ + off, bz - az);
  // Pre-scale by mu0/(4*pi) = 1e-7 T*m/A
  store<f32>(SEG_CUR + off, currentAmps * <f32>1e-7);
}

function addHelicalSolenoid(
  startIdx: i32,
  segCount: i32,
  turns: f32,
  radius: f32,
  zStart: f32,
  zEnd: f32,
  cx: f32,
  cy: f32,
  tiltX: f32,
  currentAmps: f32
): i32 {
  const twoPi: f32 = <f32>6.283185307179586;
  const ct: f32 = Mathf.cos(tiltX);
  const st: f32 = Mathf.sin(tiltX);

  let prevX: f32 = 0.0;
  let prevY: f32 = 0.0;
  let prevZ: f32 = 0.0;

  for (let i: i32 = 0; i <= segCount; i++) {
    const t: f32 = <f32>i / <f32>segCount;
    const ang: f32 = t * turns * twoPi;
    const lx: f32 = radius * Mathf.cos(ang);
    const ly: f32 = radius * Mathf.sin(ang);
    const lz: f32 = zStart + (zEnd - zStart) * t;

    // Rotate around X axis by tiltX, then translate
    const wx: f32 = cx + lx;
    const wy: f32 = cy + (ly * ct - lz * st);
    const wz: f32 = ly * st + lz * ct;

    if (i > 0) {
      setSeg(startIdx + i - 1, prevX, prevY, prevZ, wx, wy, wz, currentAmps);
    }
    prevX = wx;
    prevY = wy;
    prevZ = wz;
  }
  return startIdx + segCount;
}

function addDipoleRing(
  startIdx: i32,
  segCount: i32,
  radius: f32,
  px: f32, py: f32, pz: f32,
  tiltY: f32,
  equivCurrent: f32
): i32 {
  const twoPi: f32 = <f32>6.283185307179586;
  const ct: f32 = Mathf.cos(tiltY);
  const st: f32 = Mathf.sin(tiltY);

  let prevX: f32 = 0.0;
  let prevY: f32 = 0.0;
  let prevZ: f32 = 0.0;

  for (let i: i32 = 0; i <= segCount; i++) {
    const ang: f32 = (<f32>i / <f32>segCount) * twoPi;
    const lx: f32 = radius * Mathf.cos(ang);
    const ly: f32 = radius * Mathf.sin(ang);
    const wx: f32 = px + lx * ct;
    const wy: f32 = py + ly;
    const wz: f32 = pz - lx * st;

    if (i > 0) {
      setSeg(startIdx + i - 1, prevX, prevY, prevZ, wx, wy, wz, equivCurrent);
    }
    prevX = wx;
    prevY = wy;
    prevZ = wz;
  }
  return startIdx + segCount;
}

export function initMagneticScene(): void {
  let idx: i32 = 0;
  // Helmholtz coil A
  idx = addHelicalSolenoid(idx, 96, 3.0, 0.14, -0.09, -0.05, 0.0, 0.0, 0.0, 18.5);
  // Helmholtz coil B
  idx = addHelicalSolenoid(idx, 96, 3.0, 0.14, 0.05, 0.09, 0.0, 0.0, 0.0, 18.5);
  // Tilted steering coil C
  idx = addHelicalSolenoid(idx, 128, 4.0, 0.11, -0.06, 0.06, 0.015, -0.01, 0.35, -11.2);
  // Two equivalent Amperian rings for permanent dipole magnets
  idx = addDipoleRing(idx, 96, 0.032, -0.03, 0.02, -0.015, 0.42, 65.0);
  idx = addDipoleRing(idx, 96, 0.028, 0.035, -0.025, 0.02, -0.58, -58.0);

  // Initialize 16 test magnetic dipole probes inside the bore
  for (let d: i32 = 0; d < DIPOLE_COUNT; d++) {
    const base: usize = DIPOLE_BUF + (<usize>d << 5);
    const t: f32 = <f32>d * <f32>0.3926991;
    const px: f32 = <f32>0.045 * Mathf.cos(t);
    const py: f32 = <f32>0.045 * Mathf.sin(t);
    const pz: f32 = <f32>(-0.04) + <f32>0.0053 * <f32>d;
    const mx: f32 = <f32>1.2 * Mathf.sin(t * <f32>1.7);
    const my: f32 = <f32>1.2 * Mathf.cos(t * <f32>1.3);
    const mz: f32 = <f32>1.8;
    store<f32>(base + 0, px);
    store<f32>(base + 4, py);
    store<f32>(base + 8, pz);
    store<f32>(base + 12, mx);
    store<f32>(base + 16, my);
    store<f32>(base + 20, mz);
  }
}
