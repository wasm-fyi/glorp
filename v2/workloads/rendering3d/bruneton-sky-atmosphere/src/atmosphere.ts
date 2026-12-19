import { clampf } from "./math";

// Physical Earth atmosphere constants (distances in kilometers)
export const R_GROUND: f32 = 6360.0;
export const R_ATMO: f32 = 6460.0;
export const H_RAYLEIGH: f32 = 8.0;
export const H_MIE: f32 = 1.2;
export const MIE_G: f32 = 0.80;

// Scattering & extinction coefficients at sea level (km^-1)
export const BETA_R_R: f32 = 5.802e-3;
export const BETA_R_G: f32 = 13.558e-3;
export const BETA_R_B: f32 = 33.100e-3;

export const BETA_M_SCAT: f32 = 3.996e-3;
export const BETA_M_ABS: f32 = 0.444e-3;
export const BETA_M_EXT: f32 = BETA_M_SCAT + BETA_M_ABS;

export const BETA_O_R: f32 = 0.650e-3;
export const BETA_O_G: f32 = 1.881e-3;
export const BETA_O_B: f32 = 0.085e-3;

// Ground albedo for multi-scattering bounce
export const GROUND_ALBEDO_R: f32 = 0.24;
export const GROUND_ALBEDO_G: f32 = 0.26;
export const GROUND_ALBEDO_B: f32 = 0.22;

// Medium evaluation scratch buffer (8 f32s: scatR/G/B, extR/G/B, rayDens, mieDens)
export const MED_SCRATCH: usize = memory.data(32);

@inline
export function evalMedium(r: f32, outPtr: usize): void {
  const h: f32 = Mathf.max(<f32>0.0, r - R_GROUND);
  const dRay: f32 = Mathf.exp(-h / H_RAYLEIGH);
  const dMie: f32 = Mathf.exp(-h / H_MIE);
  const dOzone: f32 = Mathf.max(<f32>0.0, <f32>1.0 - Mathf.abs(h - <f32>25.0) / <f32>15.0);

  const scatR: f32 = BETA_R_R * dRay + BETA_M_SCAT * dMie;
  const scatG: f32 = BETA_R_G * dRay + BETA_M_SCAT * dMie;
  const scatB: f32 = BETA_R_B * dRay + BETA_M_SCAT * dMie;

  const extR: f32 = scatR + BETA_M_ABS * dMie + BETA_O_R * dOzone;
  const extG: f32 = scatG + BETA_M_ABS * dMie + BETA_O_G * dOzone;
  const extB: f32 = scatB + BETA_M_ABS * dMie + BETA_O_B * dOzone;

  store<f32>(outPtr + 0, scatR);
  store<f32>(outPtr + 4, scatG);
  store<f32>(outPtr + 8, scatB);
  store<f32>(outPtr + 12, extR);
  store<f32>(outPtr + 16, extG);
  store<f32>(outPtr + 20, extB);
  store<f32>(outPtr + 24, dRay);
  store<f32>(outPtr + 28, dMie);
}

// Bruneton (2017) horizon-aware transmittance LUT parameterization
@inline
export function uvToTransmittanceParams(u: f32, v: f32, outPtr: usize): void {
  const H: f32 = Mathf.sqrt(R_ATMO * R_ATMO - R_GROUND * R_GROUND);
  const rho: f32 = H * clampf(v, <f32>0.0, <f32>1.0);
  const r: f32 = Mathf.sqrt(rho * rho + R_GROUND * R_GROUND);

  const dMin: f32 = R_ATMO - r;
  const dMax: f32 = rho + H;
  const d: f32 = dMin + clampf(u, <f32>0.0, <f32>1.0) * (dMax - dMin);
  let mu: f32 = <f32>1.0;
  if (d > <f32>1e-4) {
    mu = (H * H - rho * rho - d * d) / (<f32>2.0 * r * d);
  }
  mu = clampf(mu, <f32>-1.0, <f32>1.0);
  store<f32>(outPtr + 0, r);
  store<f32>(outPtr + 4, mu);
}

@inline
export function transmittanceParamsToUV(r: f32, mu: f32, outPtr: usize): void {
  const H: f32 = Mathf.sqrt(R_ATMO * R_ATMO - R_GROUND * R_GROUND);
  const rho: f32 = Mathf.sqrt(Mathf.max(<f32>0.0, r * r - R_GROUND * R_GROUND));
  const disc: f32 = r * r * (mu * mu - <f32>1.0) + R_ATMO * R_ATMO;
  const d: f32 = Mathf.max(<f32>0.0, -r * mu + Mathf.sqrt(Mathf.max(<f32>0.0, disc)));
  const dMin: f32 = R_ATMO - r;
  const dMax: f32 = rho + H;
  const xMu: f32 = (dMax > dMin + <f32>1e-5) ? (d - dMin) / (dMax - dMin) : <f32>0.0;
  const xR: f32 = rho / H;
  store<f32>(outPtr + 0, clampf(xMu, <f32>0.0, <f32>1.0));
  store<f32>(outPtr + 4, clampf(xR, <f32>0.0, <f32>1.0));
}
