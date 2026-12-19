import {
  CSF_WEIGHTS,
  PLANE_A_PTR,
  PLANE_B_PTR,
  SCALE_BYTE_OFF,
  SUB_HH_D,
  SUB_HH_R,
  SUB_HL_D,
  SUB_HL_R,
  SUB_LH_D,
  SUB_LH_R,
  SUB_LL_D,
  SUB_LL_R,
} from "./constants";

@external("vmaf_mem", "vmaf_store_plane")
declare function vmafStorePlane(bank: i32, byteOff: i32, srcPtr: usize, nbytes: i32): void;

@external("vmaf_mem", "vmaf_load_plane")
declare function vmafLoadPlane(bank: i32, byteOff: i32, dstPtr: usize, nbytes: i32): void;

@external("vmaf_mem", "vmaf_adm_subband_l1_q8")
declare function vmafAdmSubbandL1Q8(byteOff: i32, count: i32): i64;

/**
 * 1-level 2D Haar/CDF-style orthonormal wavelet decomposition of (w x h) plane
 * into 4 subbands (LL, LH, HL, HH) of size (w/2 x h/2).
 */
function dwt2dLevel(
  srcPtr: usize,
  w: i32,
  h: i32,
  llPtr: usize,
  lhPtr: usize,
  hlPtr: usize,
  hhPtr: usize
): void {
  const hw = w >> 1;
  const hh = h >> 1;
  const half: f32 = 0.5;

  for (let y: i32 = 0; y < hh; y++) {
    const r0 = srcPtr + <usize>((2 * y * w) << 2);
    const r1 = srcPtr + <usize>(((2 * y + 1) * w) << 2);
    const dstOff = y * hw;

    for (let x: i32 = 0; x < hw; x++) {
      const x2 = x << 1;
      const a = load<f32>(r0 + <usize>(x2 << 2));
      const b = load<f32>(r0 + <usize>((x2 + 1) << 2));
      const c = load<f32>(r1 + <usize>(x2 << 2));
      const d = load<f32>(r1 + <usize>((x2 + 1) << 2));

      const ll = (a + b + c + d) * half;
      const lh = (a - b + c - d) * half;
      const hl = (a + b - c - d) * half;
      const hhVal = (a - b - c + d) * half;

      const out = <usize>((dstOff + x) << 2);
      store<f32>(llPtr + out, ll);
      store<f32>(lhPtr + out, lh);
      store<f32>(hlPtr + out, hl);
      store<f32>(hhPtr + out, hhVal);
    }
  }
}

export class AdmResult {
  adm2: f64 = 0.0;
  dlm: f64 = 0.0;
  aim: f64 = 0.0;
  tailSubbandL1Sum: i64 = 0;
}

/**
 * Computes VMAF ADM2 (Additive Distortion Metric):
 * 4-scale DWT -> decouples distorted subbands into Restored Detail (R) and Additive Artifact (A)
 * -> CSF weighting -> minkowski p=3 pooling across scales and orientations.
 */
export function computeAdmFeatures(refPtr: usize, disPtr: usize, w0: i32, h0: i32, out: AdmResult): void {
  const n0 = w0 * h0;
  memory.copy(PLANE_A_PTR, refPtr, n0 << 2);
  memory.copy(PLANE_B_PTR, disPtr, n0 << 2);

  let w = w0;
  let h = h0;
  let numAccum: f64 = 0.0;
  let denAccum: f64 = 0.0;
  let dlmAccum: f64 = 0.0;
  let aimAccum: f64 = 0.0;
  let tailL1: i64 = 0;

  for (let s: i32 = 0; s < 4; s++) {
    dwt2dLevel(PLANE_A_PTR, w, h, SUB_LL_R, SUB_LH_R, SUB_HL_R, SUB_HH_R);
    dwt2dLevel(PLANE_B_PTR, w, h, SUB_LL_D, SUB_LH_D, SUB_HL_D, SUB_HH_D);

    const hw = w >> 1;
    const hh = h >> 1;
    const subN = hw * hh;

    // Store decoupled detail & artifact maps into $pyr_mem bank 2 and sum L1 via tail-call WAT
    const subOff = SCALE_BYTE_OFF[s] & 0xffff;
    vmafStorePlane(2, subOff, SUB_LH_R, subN << 2);
    tailL1 += vmafAdmSubbandL1Q8(subOff, subN);

    const wLH = <f64>CSF_WEIGHTS[s * 3 + 0];
    const wHL = <f64>CSF_WEIGHTS[s * 3 + 1];
    const wHH = <f64>CSF_WEIGHTS[s * 3 + 2];

    let sRef3: f64 = 0.0;
    let sRest3: f64 = 0.0;
    let sArt3: f64 = 0.0;

    for (let i: i32 = 0; i < subN; i++) {
      const off = <usize>(i << 2);
      // LH
      {
        const r = <f64>load<f32>(SUB_LH_R + off);
        const d = <f64>load<f32>(SUB_LH_D + off);
        let k = (r * d) / (r * r + 1e-6);
        if (k < 0.0) k = 0.0;
        if (k > 1.0) k = 1.0;
        const rest = k * r;
        const art = d - rest;
        const rw = Math.abs(r) * wLH;
        const aw = Math.abs(art) * wLH;
        const dw = Math.abs(rest) * wLH;
        sRef3 += rw * rw * rw;
        sRest3 += dw * dw * dw;
        // Contrast masking attenuation for additive artifacts
        const mask = 1.0 / (1.0 + 0.015 * Math.abs(r));
        const am = aw * mask;
        sArt3 += am * am * am;
      }
      // HL
      {
        const r = <f64>load<f32>(SUB_HL_R + off);
        const d = <f64>load<f32>(SUB_HL_D + off);
        let k = (r * d) / (r * r + 1e-6);
        if (k < 0.0) k = 0.0;
        if (k > 1.0) k = 1.0;
        const rest = k * r;
        const art = d - rest;
        const rw = Math.abs(r) * wHL;
        const aw = Math.abs(art) * wHL;
        const dw = Math.abs(rest) * wHL;
        sRef3 += rw * rw * rw;
        sRest3 += dw * dw * dw;
        const mask = 1.0 / (1.0 + 0.015 * Math.abs(r));
        const am = aw * mask;
        sArt3 += am * am * am;
      }
      // HH
      {
        const r = <f64>load<f32>(SUB_HH_R + off);
        const d = <f64>load<f32>(SUB_HH_D + off);
        let k = (r * d) / (r * r + 1e-6);
        if (k < 0.0) k = 0.0;
        if (k > 1.0) k = 1.0;
        const rest = k * r;
        const art = d - rest;
        const rw = Math.abs(r) * wHH;
        const aw = Math.abs(art) * wHH;
        const dw = Math.abs(rest) * wHH;
        sRef3 += rw * rw * rw;
        sRest3 += dw * dw * dw;
        const mask = 1.0 / (1.0 + 0.015 * Math.abs(r));
        const am = aw * mask;
        sArt3 += am * am * am;
      }
    }

    const refPool = Math.pow(sRef3, 1.0 / 3.0);
    const restPool = Math.pow(sRest3, 1.0 / 3.0);
    const artPool = Math.pow(sArt3, 1.0 / 3.0);

    denAccum += refPool;
    numAccum += restPool - 0.55 * artPool;
    dlmAccum += refPool - restPool;
    aimAccum += artPool;

    // Next wavelet scale operates on LL subband
    memory.copy(PLANE_A_PTR, SUB_LL_R, subN << 2);
    memory.copy(PLANE_B_PTR, SUB_LL_D, subN << 2);
    w = hw;
    h = hh;
  }

  let adm2 = denAccum > 1e-6 ? numAccum / denAccum : 1.0;
  if (adm2 < 0.0) adm2 = 0.0;
  if (adm2 > 1.0) adm2 = 1.0;

  out.adm2 = adm2;
  out.dlm = denAccum > 1e-6 ? dlmAccum / denAccum : 0.0;
  out.aim = denAccum > 1e-6 ? aimAccum / denAccum : 0.0;
  out.tailSubbandL1Sum = tailL1;
}
