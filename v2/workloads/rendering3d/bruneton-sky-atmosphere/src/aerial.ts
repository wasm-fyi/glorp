import { integrateSkyRay, sampleSkyView, sampleTransmittance } from "./lut";
import { R_GROUND } from "./atmosphere";
import { clampf, lerpf, PI, tonemapACES_SIMD } from "./math";

export const FROX_W: i32 = 12;
export const FROX_H: i32 = 12;
export const FROX_D: i32 = 12;
export const FROX_MAX_DIST_KM: f32 = 42.0;
export const FROX_VOL: usize = memory.data(FROX_W * FROX_H * FROX_D * 16);

export const IMG_W: i32 = 128;
export const IMG_H: i32 = 64;
export const FRAME_BUF: usize = memory.data(IMG_W * IMG_H * 4);

const TMP_RGBA: usize = memory.data(16);
const TMP_TRANS: usize = memory.data(16);

export function buildAerialPerspectiveVolume(camAltKm: f32, sunX: f32, sunY: f32, sunZ: f32): void {
  const camR: f32 = R_GROUND + camAltKm;
  for (let y: i32 = 0; y < FROX_H; y++) {
    const ny: f32 = (<f32>y + <f32>0.5) / <f32>FROX_H;
    const pitch: f32 = (ny - <f32>0.42) * <f32>0.85;
    for (let x: i32 = 0; x < FROX_W; x++) {
      const nx: f32 = (<f32>x + <f32>0.5) / <f32>FROX_W;
      const yaw: f32 = (nx - <f32>0.5) * <f32>1.55;
      const cp: f32 = Mathf.cos(pitch);
      const dx: f32 = cp * Mathf.cos(yaw);
      const dy: f32 = Mathf.sin(pitch);
      const dz: f32 = cp * Mathf.sin(yaw);

      for (let z: i32 = 0; z < FROX_D; z++) {
        const distKm: f32 = ((<f32>z + <f32>0.5) / <f32>FROX_D) * FROX_MAX_DIST_KM;
        const dst = FROX_VOL + (<usize>((z * FROX_H + y) * FROX_W + x) << 4);
        integrateSkyRay(<f32>0.0, camR, <f32>0.0, dx, dy, dz, sunX, sunY, sunZ, distKm, 10, dst);
      }
    }
  }
}

@inline
function mountainHeight(x: f32, z: f32): f32 {
  const r1: f32 = Mathf.sin(x * <f32>0.21 + z * <f32>0.13) * <f32>1.4;
  const r2: f32 = Mathf.cos(x * <f32>0.47 - z * <f32>0.38) * <f32>0.65;
  const ridge: f32 = <f32>1.0 - Mathf.abs(Mathf.sin(x * <f32>0.11 - z * <f32>0.09));
  return Mathf.max(<f32>0.05, <f32>0.35 + ridge * <f32>2.1 + r1 + r2);
}

export function sampleAerialFroxel(u: f32, v: f32, distKm: f32, outRGBA: usize): void {
  const fx: f32 = clampf(u, <f32>0.0, <f32>1.0) * <f32>(FROX_W - 1);
  const fy: f32 = clampf(v, <f32>0.0, <f32>1.0) * <f32>(FROX_H - 1);
  const fz: f32 = clampf(distKm / FROX_MAX_DIST_KM, <f32>0.0, <f32>1.0) * <f32>(FROX_D - 1);

  const ix: i32 = <i32>Mathf.floor(fx);
  const iy: i32 = <i32>Mathf.floor(fy);
  const iz0: i32 = <i32>Mathf.floor(fz);
  const iz1: i32 = iz0 + 1 < FROX_D ? iz0 + 1 : iz0;
  const tz: f32 = fz - <f32>iz0;

  const p0 = FROX_VOL + (<usize>((iz0 * FROX_H + iy) * FROX_W + ix) << 4);
  const p1 = FROX_VOL + (<usize>((iz1 * FROX_H + iy) * FROX_W + ix) << 4);
  const c0 = v128.load(p0);
  const c1 = v128.load(p1);
  v128.store(outRGBA, f32x4.add(c0, f32x4.mul(f32x4.sub(c1, c0), f32x4.splat(tz))));
}

export function renderSkyAndTerrainFrame(
  camAltKm: f32,
  sunX: f32, sunY: f32, sunZ: f32,
  sunIrradiance: f32,
  exposure: f32
): void {
  const camR: f32 = R_GROUND + camAltKm;
  for (let py: i32 = 0; py < IMG_H; py++) {
    const ny: f32 = (<f32>py + <f32>0.5) / <f32>IMG_H;
    const pitch: f32 = (ny - <f32>0.42) * <f32>0.85;
    const cp: f32 = Mathf.cos(pitch);
    const sp: f32 = Mathf.sin(pitch);

    for (let px: i32 = 0; px < IMG_W; px++) {
      const nx: f32 = (<f32>px + <f32>0.5) / <f32>IMG_W;
      const yaw: f32 = (nx - <f32>0.5) * <f32>1.55;
      const dx: f32 = cp * Mathf.cos(yaw);
      const dy: f32 = sp;
      const dz: f32 = cp * Mathf.sin(yaw);

      // Ray-march distant planetary terrain ridge silhouette when looking near/below horizon
      let hitTerrain: bool = false;
      let hitDist: f32 = 0.0;
      let hitX: f32 = 0.0, hitY: f32 = camAltKm, hitZ: f32 = 0.0;
      if (dy < <f32>0.12) {
        let t: f32 = 1.5;
        for (let step: i32 = 0; step < 18; step++) {
          const rx: f32 = dx * t;
          const ry: f32 = camAltKm + dy * t;
          const rz: f32 = dz * t;
          const mh: f32 = mountainHeight(rx, rz);
          if (ry <= mh) {
            hitTerrain = true;
            hitDist = t;
            hitX = rx; hitY = mh; hitZ = rz;
            break;
          }
          t += <f32>1.2 + t * <f32>0.12;
        }
      }

      let rOut: f32 = 0.0, gOut: f32 = 0.0, bOut: f32 = 0.0;
      if (hitTerrain) {
        const eps: f32 = 0.15;
        const hx: f32 = mountainHeight(hitX + eps, hitZ) - mountainHeight(hitX - eps, hitZ);
        const hz: f32 = mountainHeight(hitX, hitZ + eps) - mountainHeight(hitX, hitZ - eps);
        const nLen: f32 = Mathf.sqrt(hx * hx + <f32>4.0 * eps * eps + hz * hz);
        const nX: f32 = -hx / nLen;
        const nY: f32 = (<f32>2.0 * eps) / nLen;
        const nZ: f32 = -hz / nLen;

        const ndotl: f32 = Mathf.max(<f32>0.0, nX * sunX + nY * sunY + nZ * sunZ);
        sampleTransmittance(R_GROUND + hitY, sunY, TMP_TRANS);
        const sunTR = load<f32>(TMP_TRANS + 0);
        const sunTG = load<f32>(TMP_TRANS + 4);
        const sunTB = load<f32>(TMP_TRANS + 8);

        // Snow-capped granite terrain albedo
        const snow: f32 = clampf((hitY - <f32>1.6) * <f32>1.5, <f32>0.0, <f32>1.0);
        const albR: f32 = lerpf(<f32>0.18, <f32>0.72, snow);
        const albG: f32 = lerpf(<f32>0.21, <f32>0.75, snow);
        const albB: f32 = lerpf(<f32>0.16, <f32>0.80, snow);

        const skyAmb: f32 = 0.08;
        const surfR: f32 = albR * (sunTR * ndotl * sunIrradiance / PI + skyAmb);
        const surfG: f32 = albG * (sunTG * ndotl * sunIrradiance / PI + skyAmb * <f32>1.15);
        const surfB: f32 = albB * (sunTB * ndotl * sunIrradiance / PI + skyAmb * <f32>1.45);

        sampleAerialFroxel(nx, ny, hitDist, TMP_RGBA);
        const aerR = load<f32>(TMP_RGBA + 0) * sunIrradiance;
        const aerG = load<f32>(TMP_RGBA + 4) * sunIrradiance;
        const aerB = load<f32>(TMP_RGBA + 8) * sunIrradiance;
        const aerT = load<f32>(TMP_RGBA + 12);

        rOut = surfR * aerT + aerR;
        gOut = surfG * aerT + aerG;
        bOut = surfB * aerT + aerB;
      } else {
        sampleSkyView(dx, dy, dz, TMP_RGBA);
        rOut = load<f32>(TMP_RGBA + 0) * sunIrradiance;
        gOut = load<f32>(TMP_RGBA + 4) * sunIrradiance;
        bOut = load<f32>(TMP_RGBA + 8) * sunIrradiance;

        // Crisp solar disk + limb darkening when ray intersects sun solid angle
        const cosSun: f32 = dx * sunX + dy * sunY + dz * sunZ;
        if (cosSun > <f32>0.9994 && dy > <f32>-0.02) {
          sampleTransmittance(camR, dy, TMP_TRANS);
          const disk: f32 = clampf((cosSun - <f32>0.9994) / <f32>0.0005, <f32>0.0, <f32>1.0) * <f32>35.0;
          rOut += load<f32>(TMP_TRANS + 0) * disk;
          gOut += load<f32>(TMP_TRANS + 4) * disk;
          bOut += load<f32>(TMP_TRANS + 8) * disk;
        }
      }

      const hdr = f32x4(rOut, gOut, bOut, <f32>1.0);
      const rgba8 = tonemapACES_SIMD(hdr, exposure);
      store<u32>(FRAME_BUF + (<usize>(py * IMG_W + px) << 2), rgba8);
    }
  }
}
