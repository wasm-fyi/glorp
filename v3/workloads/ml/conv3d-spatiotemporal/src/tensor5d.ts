import { arenaAllocF32, Rng } from "./arena";

// NCDHW 5D Volumetric Tensor
export class Tensor5D {
  readonly n: i32;
  readonly c: i32;
  readonly d: i32;
  readonly h: i32;
  readonly w: i32;
  readonly ptr: usize;
  readonly size: i32;

  constructor(n: i32, c: i32, d: i32, h: i32, w: i32) {
    this.n = n;
    this.c = c;
    this.d = d;
    this.h = h;
    this.w = w;
    this.size = n * c * d * h * w;
    this.ptr = arenaAllocF32(this.size);
  }

  @inline
  index(ni: i32, ci: i32, di: i32, hi: i32, wi: i32): usize {
    const off = ((((ni * this.c + ci) * this.d + di) * this.h + hi) * this.w + wi);
    return this.ptr + <usize>(off << 2);
  }

  @inline
  get(ni: i32, ci: i32, di: i32, hi: i32, wi: i32): f32 {
    return load<f32>(this.index(ni, ci, di, hi, wi));
  }

  @inline
  set(ni: i32, ci: i32, di: i32, hi: i32, wi: i32, val: f32): void {
    store<f32>(this.index(ni, ci, di, hi, wi), val);
  }
}

export function fillVideoClipTensor(t: Tensor5D, rng: Rng): void {
  // Synthesize spatiotemporal moving-blob + ripple video clip in NCDHW
  for (let ni: i32 = 0; ni < t.n; ni++) {
    for (let di: i32 = 0; di < t.d; di++) {
      const cx: f32 = 4.0 + <f32>di * 0.65;
      const cy: f32 = 4.0 + <f32>di * 0.45;
      for (let hi: i32 = 0; hi < t.h; hi++) {
        for (let wi: i32 = 0; wi < t.w; wi++) {
          const dx = <f32>wi - cx;
          const dy = <f32>hi - cy;
          const dist2 = dx * dx + dy * dy;
          const blob: f32 = dist2 < 12.0 ? 0.75 - dist2 * 0.05 : -0.25;
          for (let ci: i32 = 0; ci < t.c; ci++) {
            const jitter = rng.nextDyadicF32(0.03125);
            const chPhase: f32 = ci == 0 ? 1.0 : (ci == 1 ? -0.5 : 0.25);
            t.set(ni, ci, di, hi, wi, blob * chPhase + jitter);
          }
        }
      }
    }
  }
}

export function fillCtVoxelTensor(t: Tensor5D, rng: Rng): void {
  // Synthesize 3D ellipsoidal organ + nodule Hounsfield voxel volume
  for (let ni: i32 = 0; ni < t.n; ni++) {
    for (let di: i32 = 0; di < t.d; di++) {
      const dz = <f32>di - <f32>t.d * 0.5;
      for (let hi: i32 = 0; hi < t.h; hi++) {
        const dy = <f32>hi - <f32>t.h * 0.5;
        for (let wi: i32 = 0; wi < t.w; wi++) {
          const dx = <f32>wi - <f32>t.w * 0.5;
          const r2 = dx * dx * 0.04 + dy * dy * 0.05 + dz * dz * 0.06;
          const baseVal: f32 = r2 < 1.0 ? 0.8 - r2 * 0.4 : -0.4;
          for (let ci: i32 = 0; ci < t.c; ci++) {
            const grad: f32 = ci == 0 ? baseVal : (dx + dy - dz) * 0.03125;
            t.set(ni, ci, di, hi, wi, grad + rng.nextDyadicF32(0.015625));
          }
        }
      }
    }
  }
}

export function allocWeightsF32(count: i32, rng: Rng, scale: f32): usize {
  const ptr = arenaAllocF32(count);
  for (let i: i32 = 0; i < count; i++) {
    store<f32>(ptr + <usize>(i << 2), rng.nextDyadicF32(scale));
  }
  return ptr;
}
