export const NX: i32 = 48;
export const NY: i32 = 48;
export const NS: i32 = 4;
export const N_CELLS: i32 = NX * NY;
export const DX: f64 = 1.0 / <f64>NX;
export const DY: f64 = 1.0 / <f64>NY;

// Static zero-GC memory arenas (reset explicitly at start of every run)
const FIELD_BYTES: i32 = N_CELLS * NS * 8;
const UFACE_BYTES: i32 = (NX + 1) * NY * 8;
const VFACE_BYTES: i32 = NX * (NY + 1) * 8;

export const PTR_A: usize = memory.data(FIELD_BYTES);
export const PTR_B: usize = memory.data(FIELD_BYTES);
export const PTR_U: usize = memory.data(UFACE_BYTES);
export const PTR_V: usize = memory.data(VFACE_BYTES);

@inline
export function idxCell(x: i32, y: i32, s: i32): usize {
  return <usize>(((y * NX + x) * NS + s) << 3);
}

@inline
export function getC(base: usize, x: i32, y: i32, s: i32): f64 {
  return load<f64>(base + idxCell(x, y, s));
}

@inline
export function setC(base: usize, x: i32, y: i32, s: i32, v: f64): void {
  store<f64>(base + idxCell(x, y, s), v);
}

@inline
export function getU(ix: i32, y: i32): f64 {
  return load<f64>(PTR_U + <usize>((y * (NX + 1) + ix) << 3));
}

@inline
export function setU(ix: i32, y: i32, v: f64): void {
  store<f64>(PTR_U + <usize>((y * (NX + 1) + ix) << 3), v);
}

@inline
export function getV(x: i32, iy: i32): f64 {
  return load<f64>(PTR_V + <usize>((iy * NX + x) << 3));
}

@inline
export function setV(x: i32, iy: i32, v: f64): void {
  store<f64>(PTR_V + <usize>((iy * NX + x) << 3), v);
}

function streamfunction(x: f64, y: f64, t: f64, mode: i32): f64 {
  const PI: f64 = 3.141592653589793;
  if (mode == 0) {
    // Double-gyre unsteady streamfunction vanishing on all walls [0,1]^2
    const eps: f64 = 0.22;
    const omega: f64 = 2.0 * PI * 1.5;
    const a: f64 = eps * Math.sin(omega * t);
    const b: f64 = 1.0 - 2.0 * eps * Math.sin(omega * t);
    const f: f64 = a * x * x + b * x;
    return 0.14 * Math.sin(PI * f) * Math.sin(PI * y);
  } else {
    // Multi-vortex Taylor-Green mixer vanishing on all boundary walls [0,1]^2
    const mod1: f64 = Math.cos(2.0 * PI * t);
    const mod2: f64 = Math.sin(2.0 * PI * t);
    return (
      0.10 * Math.sin(2.0 * PI * x) * Math.sin(2.0 * PI * y) * mod1 +
      0.08 * Math.sin(PI * x) * Math.sin(PI * y) * mod2
    );
  }
}

export function buildSolenoidalVelocity(t: f64, mode: i32): void {
  for (let y: i32 = 0; y < NY; y++) {
    const yb: f64 = <f64>y * DY;
    const yt: f64 = <f64>(y + 1) * DY;
    for (let ix: i32 = 0; ix <= NX; ix++) {
      const xv: f64 = <f64>ix * DX;
      const psiB: f64 = streamfunction(xv, yb, t, mode);
      const psiT: f64 = streamfunction(xv, yt, t, mode);
      setU(ix, y, (psiT - psiB) / DY);
    }
  }
  for (let iy: i32 = 0; iy <= NY; iy++) {
    const yv: f64 = <f64>iy * DY;
    for (let x: i32 = 0; x < NX; x++) {
      const xl: f64 = <f64>x * DX;
      const xr: f64 = <f64>(x + 1) * DX;
      const psiL: f64 = streamfunction(xl, yv, t, mode);
      const psiR: f64 = streamfunction(xr, yv, t, mode);
      setV(x, iy, -(psiR - psiL) / DX);
    }
  }
}

export function initSpeciesPlumes(base: usize, mode: i32): void {
  for (let y: i32 = 0; y < NY; y++) {
    const yc: f64 = (<f64>y + 0.5) * DY;
    for (let x: i32 = 0; x < NX; x++) {
      const xc: f64 = (<f64>x + 0.5) * DX;
      let c0: f64 = 0.0;
      let c1: f64 = 0.0;
      let c3: f64 = 0.0;
      if (mode == 0) {
        // Left-half dye A, right-half dye B, central Gaussian salinity plume
        c0 = xc < 0.45 ? 1.0 : 0.02;
        c1 = xc > 0.55 ? 1.0 : 0.02;
        const dx: f64 = xc - 0.5;
        const dy: f64 = yc - 0.5;
        c3 = Math.exp(-36.0 * (dx * dx + dy * dy));
      } else {
        // Four-quadrant segregated plumes
        c0 = (xc < 0.5 && yc < 0.5) || (xc >= 0.5 && yc >= 0.5) ? 0.95 : 0.05;
        c1 = (xc >= 0.5 && yc < 0.5) || (xc < 0.5 && yc >= 0.5) ? 0.95 : 0.05;
        const r2: f64 = (xc - 0.3) * (xc - 0.3) + (yc - 0.7) * (yc - 0.7);
        c3 = 0.1 + 0.9 * Math.exp(-28.0 * r2);
      }
      setC(base, x, y, 0, c0);
      setC(base, x, y, 1, c1);
      setC(base, x, y, 2, 0.0);
      setC(base, x, y, 3, c3);
    }
  }
}
