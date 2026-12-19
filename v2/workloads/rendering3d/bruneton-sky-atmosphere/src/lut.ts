import {
  BETA_M_SCAT,
  BETA_R_B,
  BETA_R_G,
  BETA_R_R,
  evalMedium,
  GROUND_ALBEDO_B,
  GROUND_ALBEDO_G,
  GROUND_ALBEDO_R,
  MED_SCRATCH,
  MIE_G,
  R_ATMO,
  R_GROUND,
  transmittanceParamsToUV,
  uvToTransmittanceParams,
} from "./atmosphere";
import {
  clampf,
  distToSphereBoundary,
  miePhaseHG,
  PI,
  rayleighPhase,
  raySphereIntersectNearest,
  sampleLUT2D,
} from "./math";

export const TRANS_W: i32 = 128;
export const TRANS_H: i32 = 32;
export const TRANS_LUT: usize = memory.data(TRANS_W * TRANS_H * 16);

export const MS_W: i32 = 32;
export const MS_H: i32 = 32;
export const MS_LUT: usize = memory.data(MS_W * MS_H * 16);

export const SKY_W: i32 = 96;
export const SKY_H: i32 = 48;
export const SKY_LUT: usize = memory.data(SKY_W * SKY_H * 16);

const UV_SCRATCH: usize = memory.data(16);
const TRANS_SAMPLE: usize = memory.data(16);
const MS_SAMPLE: usize = memory.data(16);

export function sampleTransmittance(r: f32, mu: f32, outPtr: usize): void {
  transmittanceParamsToUV(r, mu, UV_SCRATCH);
  const u = load<f32>(UV_SCRATCH + 0);
  const v = load<f32>(UV_SCRATCH + 4);
  sampleLUT2D(TRANS_LUT, TRANS_W, TRANS_H, u, v, outPtr);
}

export function sampleMultiScatter(r: f32, muSun: f32, outPtr: usize): void {
  const u: f32 = clampf(muSun * <f32>0.5 + <f32>0.5, <f32>0.0, <f32>1.0);
  const v: f32 = clampf((r - R_GROUND) / (R_ATMO - R_GROUND), <f32>0.0, <f32>1.0);
  sampleLUT2D(MS_LUT, MS_W, MS_H, u, v, outPtr);
}

export function precomputeTransmittanceLUT(): void {
  const steps: i32 = 24;
  for (let y: i32 = 0; y < TRANS_H; y++) {
    const v: f32 = (<f32>y + <f32>0.5) / <f32>TRANS_H;
    for (let x: i32 = 0; x < TRANS_W; x++) {
      const u: f32 = (<f32>x + <f32>0.5) / <f32>TRANS_W;
      uvToTransmittanceParams(u, v, UV_SCRATCH);
      const r: f32 = load<f32>(UV_SCRATCH + 0);
      const mu: f32 = load<f32>(UV_SCRATCH + 4);

      const dMax: f32 = distToSphereBoundary(r, mu, R_ATMO);
      const dt: f32 = dMax / <f32>steps;

      let tauR: f32 = 0.0;
      let tauG: f32 = 0.0;
      let tauB: f32 = 0.0;
      for (let s: i32 = 0; s < steps; s++) {
        const t: f32 = (<f32>s + <f32>0.5) * dt;
        const rSample: f32 = Mathf.sqrt(r * r + t * t + <f32>2.0 * r * t * mu);
        evalMedium(rSample, MED_SCRATCH);
        tauR += load<f32>(MED_SCRATCH + 12) * dt;
        tauG += load<f32>(MED_SCRATCH + 16) * dt;
        tauB += load<f32>(MED_SCRATCH + 20) * dt;
      }

      const dst = TRANS_LUT + (<usize>(y * TRANS_W + x) << 4);
      store<f32>(dst + 0, Mathf.exp(-tauR));
      store<f32>(dst + 4, Mathf.exp(-tauG));
      store<f32>(dst + 8, Mathf.exp(-tauB));
      store<f32>(dst + 12, 1.0);
    }
  }
}

export function precomputeMultiScatterLUT(): void {
  const numDirs: i32 = 32;
  const marchSteps: i32 = 12;
  const goldenRatio: f32 = 1.61803399;
  const sphereWeight: f32 = (<f32>4.0 * PI) / <f32>numDirs;
  const isoPhase: f32 = <f32>1.0 / (<f32>4.0 * PI);

  for (let y: i32 = 0; y < MS_H; y++) {
    const v: f32 = (<f32>y + <f32>0.5) / <f32>MS_H;
    const r: f32 = R_GROUND + v * (R_ATMO - R_GROUND);

    for (let x: i32 = 0; x < MS_W; x++) {
      const u: f32 = (<f32>x + <f32>0.5) / <f32>MS_W;
      const muSun: f32 = u * <f32>2.0 - <f32>1.0;
      const sunX: f32 = Mathf.sqrt(Mathf.max(<f32>0.0, <f32>1.0 - muSun * muSun));
      const sunY: f32 = muSun;
      const sunZ: f32 = 0.0;

      let lumR: f32 = 0.0, lumG: f32 = 0.0, lumB: f32 = 0.0;
      let fmsR: f32 = 0.0, fmsG: f32 = 0.0, fmsB: f32 = 0.0;

      // Uniform Fibonacci sphere quadrature
      for (let d: i32 = 0; d < numDirs; d++) {
        const z: f32 = <f32>1.0 - <f32>2.0 * (<f32>d + <f32>0.5) / <f32>numDirs;
        const rad: f32 = Mathf.sqrt(Mathf.max(<f32>0.0, <f32>1.0 - z * z));
        const phi: f32 = <f32>2.0 * PI * (<f32>d / goldenRatio);
        const dirX: f32 = rad * Mathf.cos(phi);
        const dirY: f32 = z;
        const dirZ: f32 = rad * Mathf.sin(phi);

        const tAtmo = raySphereIntersectNearest(<f32>0.0, r, <f32>0.0, dirX, dirY, dirZ, R_ATMO);
        const tGround = raySphereIntersectNearest(<f32>0.0, r, <f32>0.0, dirX, dirY, dirZ, R_GROUND);
        let tMax: f32 = tAtmo;
        const hitGround: bool = tGround >= <f32>0.0 && tGround < tAtmo;
        if (hitGround) tMax = tGround;
        if (tMax <= <f32>0.0) continue;

        const dt: f32 = tMax / <f32>marchSteps;
        let trR: f32 = 1.0, trG: f32 = 1.0, trB: f32 = 1.0;
        let inR: f32 = 0.0, inG: f32 = 0.0, inB: f32 = 0.0;
        let msR: f32 = 0.0, msG: f32 = 0.0, msB: f32 = 0.0;

        for (let s: i32 = 0; s < marchSteps; s++) {
          const t: f32 = (<f32>s + <f32>0.5) * dt;
          const px: f32 = dirX * t;
          const py: f32 = r + dirY * t;
          const pz: f32 = dirZ * t;
          const rS: f32 = Mathf.sqrt(px * px + py * py + pz * pz);

          evalMedium(rS, MED_SCRATCH);
          const scatR = load<f32>(MED_SCRATCH + 0);
          const scatG = load<f32>(MED_SCRATCH + 4);
          const scatB = load<f32>(MED_SCRATCH + 8);
          const extR = load<f32>(MED_SCRATCH + 12);
          const extG = load<f32>(MED_SCRATCH + 16);
          const extB = load<f32>(MED_SCRATCH + 20);

          const stR: f32 = Mathf.exp(-extR * dt);
          const stG: f32 = Mathf.exp(-extG * dt);
          const stB: f32 = Mathf.exp(-extB * dt);

          const muS: f32 = (px * sunX + py * sunY + pz * sunZ) / rS;
          sampleTransmittance(rS, muS, TRANS_SAMPLE);
          const sunTR = load<f32>(TRANS_SAMPLE + 0);
          const sunTG = load<f32>(TRANS_SAMPLE + 4);
          const sunTB = load<f32>(TRANS_SAMPLE + 8);

          const earthShadow: f32 = raySphereIntersectNearest(px, py, pz, sunX, sunY, sunZ, R_GROUND) >= <f32>0.0 ? <f32>0.0 : <f32>1.0;

          // Analytic single-step integral (1 - exp(-ext*dt)) / ext
          const intR: f32 = extR > <f32>1e-7 ? (<f32>1.0 - stR) / extR : dt;
          const intG: f32 = extG > <f32>1e-7 ? (<f32>1.0 - stG) / extG : dt;
          const intB: f32 = extB > <f32>1e-7 ? (<f32>1.0 - stB) / extB : dt;

          inR += trR * scatR * earthShadow * sunTR * isoPhase * intR;
          inG += trG * scatG * earthShadow * sunTG * isoPhase * intG;
          inB += trB * scatB * earthShadow * sunTB * isoPhase * intB;

          msR += trR * scatR * intR;
          msG += trG * scatG * intG;
          msB += trB * scatB * intB;

          trR *= stR; trG *= stG; trB *= stB;
        }

        if (hitGround) {
          const gx: f32 = dirX * tMax;
          const gy: f32 = r + dirY * tMax;
          const gz: f32 = dirZ * tMax;
          const ndotl: f32 = Mathf.max(<f32>0.0, (gx * sunX + gy * sunY + gz * sunZ) / R_GROUND);
          sampleTransmittance(R_GROUND, ndotl, TRANS_SAMPLE);
          inR += trR * load<f32>(TRANS_SAMPLE + 0) * (GROUND_ALBEDO_R / PI) * ndotl;
          inG += trG * load<f32>(TRANS_SAMPLE + 4) * (GROUND_ALBEDO_G / PI) * ndotl;
          inB += trB * load<f32>(TRANS_SAMPLE + 8) * (GROUND_ALBEDO_B / PI) * ndotl;
        }

        lumR += inR * isoPhase * sphereWeight;
        lumG += inG * isoPhase * sphereWeight;
        lumB += inB * isoPhase * sphereWeight;

        fmsR += msR * isoPhase * sphereWeight;
        fmsG += msG * isoPhase * sphereWeight;
        fmsB += msB * isoPhase * sphereWeight;
      }

      // Infinite geometric series sum: Psi_ms = L_2nd / (1 - f_ms)
      const psiR: f32 = lumR / Mathf.max(<f32>0.05, <f32>1.0 - fmsR);
      const psiG: f32 = lumG / Mathf.max(<f32>0.05, <f32>1.0 - fmsG);
      const psiB: f32 = lumB / Mathf.max(<f32>0.05, <f32>1.0 - fmsB);

      const dst = MS_LUT + (<usize>(y * MS_W + x) << 4);
      store<f32>(dst + 0, psiR);
      store<f32>(dst + 4, psiG);
      store<f32>(dst + 8, psiB);
      store<f32>(dst + 12, 1.0);
    }
  }
}

export function integrateSkyRay(
  ox: f32, oy: f32, oz: f32,
  dx: f32, dy: f32, dz: f32,
  sunX: f32, sunY: f32, sunZ: f32,
  maxDist: f32,
  steps: i32,
  outRGBA: usize
): void {
  const tAtmo = raySphereIntersectNearest(ox, oy, oz, dx, dy, dz, R_ATMO);
  if (tAtmo < <f32>0.0) {
    store<f32>(outRGBA + 0, 0.0);
    store<f32>(outRGBA + 4, 0.0);
    store<f32>(outRGBA + 8, 0.0);
    store<f32>(outRGBA + 12, 1.0);
    return;
  }
  const tGround = raySphereIntersectNearest(ox, oy, oz, dx, dy, dz, R_GROUND);
  let tMax: f32 = tAtmo;
  if (tGround >= <f32>0.0 && tGround < tMax) tMax = tGround;
  if (maxDist > <f32>0.0 && maxDist < tMax) tMax = maxDist;

  const dt: f32 = tMax / <f32>steps;
  const cosTheta: f32 = dx * sunX + dy * sunY + dz * sunZ;
  const phR: f32 = rayleighPhase(cosTheta);
  const phM: f32 = miePhaseHG(cosTheta, MIE_G);

  let trR: f32 = 1.0, trG: f32 = 1.0, trB: f32 = 1.0;
  let lumR: f32 = 0.0, lumG: f32 = 0.0, lumB: f32 = 0.0;

  for (let s: i32 = 0; s < steps; s++) {
    const t: f32 = (<f32>s + <f32>0.5) * dt;
    const px: f32 = ox + dx * t;
    const py: f32 = oy + dy * t;
    const pz: f32 = oz + dz * t;
    const rS: f32 = Mathf.sqrt(px * px + py * py + pz * pz);

    evalMedium(rS, MED_SCRATCH);
    const scatR = load<f32>(MED_SCRATCH + 0);
    const scatG = load<f32>(MED_SCRATCH + 4);
    const scatB = load<f32>(MED_SCRATCH + 8);
    const extR = load<f32>(MED_SCRATCH + 12);
    const extG = load<f32>(MED_SCRATCH + 16);
    const extB = load<f32>(MED_SCRATCH + 20);
    const dRay = load<f32>(MED_SCRATCH + 24);
    const dMie = load<f32>(MED_SCRATCH + 28);

    const muS: f32 = (px * sunX + py * sunY + pz * sunZ) / rS;
    sampleTransmittance(rS, muS, TRANS_SAMPLE);
    const sunTR = load<f32>(TRANS_SAMPLE + 0);
    const sunTG = load<f32>(TRANS_SAMPLE + 4);
    const sunTB = load<f32>(TRANS_SAMPLE + 8);

    const earthShadow: f32 = raySphereIntersectNearest(px, py, pz, sunX, sunY, sunZ, R_GROUND) >= <f32>0.0 ? <f32>0.0 : <f32>1.0;

    sampleMultiScatter(rS, muS, MS_SAMPLE);
    const msR = load<f32>(MS_SAMPLE + 0);
    const msG = load<f32>(MS_SAMPLE + 4);
    const msB = load<f32>(MS_SAMPLE + 8);

    const phaseScatR: f32 = (BETA_R_R * dRay) * phR + (BETA_M_SCAT * dMie) * phM;
    const phaseScatG: f32 = (BETA_R_G * dRay) * phR + (BETA_M_SCAT * dMie) * phM;
    const phaseScatB: f32 = (BETA_R_B * dRay) * phR + (BETA_M_SCAT * dMie) * phM;

    const sR: f32 = earthShadow * sunTR * phaseScatR + msR * scatR;
    const sG: f32 = earthShadow * sunTG * phaseScatG + msG * scatG;
    const sB: f32 = earthShadow * sunTB * phaseScatB + msB * scatB;

    const stR: f32 = Mathf.exp(-extR * dt);
    const stG: f32 = Mathf.exp(-extG * dt);
    const stB: f32 = Mathf.exp(-extB * dt);

    const intR: f32 = extR > <f32>1e-7 ? (<f32>1.0 - stR) / extR : dt;
    const intG: f32 = extG > <f32>1e-7 ? (<f32>1.0 - stG) / extG : dt;
    const intB: f32 = extB > <f32>1e-7 ? (<f32>1.0 - stB) / extB : dt;

    lumR += trR * sR * intR;
    lumG += trG * sG * intG;
    lumB += trB * sB * intB;

    trR *= stR; trG *= stG; trB *= stB;
  }

  store<f32>(outRGBA + 0, lumR);
  store<f32>(outRGBA + 4, lumG);
  store<f32>(outRGBA + 8, lumB);
  store<f32>(outRGBA + 12, (trR + trG + trB) * <f32>0.33333334);
}

export function precomputeSkyViewLUT(camAltKm: f32, sunX: f32, sunY: f32, sunZ: f32): void {
  const camR: f32 = R_GROUND + camAltKm;
  for (let y: i32 = 0; y < SKY_H; y++) {
    const v: f32 = (<f32>y + <f32>0.5) / <f32>SKY_H;
    // Non-linear horizon concentration (Hillaire 2020)
    const vAdj: f32 = v - <f32>0.5;
    const lat: f32 = (vAdj >= <f32>0.0 ? <f32>1.0 : <f32>-1.0) * (<f32>4.0 * vAdj * vAdj) * (PI * <f32>0.5);
    const cosLat: f32 = Mathf.cos(lat);
    const sinLat: f32 = Mathf.sin(lat);

    for (let x: i32 = 0; x < SKY_W; x++) {
      const u: f32 = (<f32>x + <f32>0.5) / <f32>SKY_W;
      const azim: f32 = u * <f32>2.0 * PI;
      const dx: f32 = cosLat * Mathf.cos(azim);
      const dy: f32 = sinLat;
      const dz: f32 = cosLat * Mathf.sin(azim);

      const dst = SKY_LUT + (<usize>(y * SKY_W + x) << 4);
      integrateSkyRay(<f32>0.0, camR, <f32>0.0, dx, dy, dz, sunX, sunY, sunZ, <f32>-1.0, 20, dst);
    }
  }
}

export function sampleSkyView(dx: f32, dy: f32, dz: f32, outRGBA: usize): void {
  const lat: f32 = Mathf.asin(clampf(dy, <f32>-1.0, <f32>1.0));
  const azim: f32 = Mathf.atan2(dz, dx);
  const u: f32 = (azim < <f32>0.0 ? azim + <f32>2.0 * PI : azim) / (<f32>2.0 * PI);
  const sgn: f32 = lat >= <f32>0.0 ? <f32>1.0 : <f32>-1.0;
  const v: f32 = <f32>0.5 + sgn * <f32>0.5 * Mathf.sqrt(Mathf.abs(lat) / (PI * <f32>0.5));
  sampleLUT2D(SKY_LUT, SKY_W, SKY_H, u, v, outRGBA);
}
