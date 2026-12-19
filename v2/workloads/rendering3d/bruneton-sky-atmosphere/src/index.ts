import "./abort";
import { R_GROUND } from "./atmosphere";
import {
  MS_H,
  MS_LUT,
  MS_W,
  precomputeMultiScatterLUT,
  precomputeSkyViewLUT,
  precomputeTransmittanceLUT,
  sampleMultiScatter,
  sampleSkyView,
  sampleTransmittance,
  SKY_H,
  SKY_LUT,
  SKY_W,
  TRANS_H,
  TRANS_LUT,
  TRANS_W,
} from "./lut";
import { buildAerialPerspectiveVolume, FRAME_BUF, IMG_H, IMG_W, renderSkyAndTerrainFrame } from "./aerial";

const CHECK_BUF: usize = memory.data(32);

function selfCheck(): bool {
  // 1. Transmittance at ground looking straight up (mu = 1.0): Rayleigh scatters blue more than red -> T_R > T_B
  sampleTransmittance(R_GROUND, <f32>1.0, CHECK_BUF);
  const tr = load<f32>(CHECK_BUF + 0);
  const tb = load<f32>(CHECK_BUF + 8);
  if (isNaN(tr) || isNaN(tb) || tr <= tb || tr > <f32>1.0 || tb <= <f32>0.2) {
    return false;
  }

  // 2. Multi-scattering LUT at sea level, noon sun must be strictly positive & finite
  sampleMultiScatter(R_GROUND, <f32>0.8, CHECK_BUF);
  const msB = load<f32>(CHECK_BUF + 8);
  if (isNaN(msB) || msB <= <f32>0.0) {
    return false;
  }

  return true;
}

@inline
function hashFloatBuffer(hIn: u64, ptr: usize, numFloats: i32): u64 {
  let h = hIn;
  for (let i: i32 = 0; i < numFloats; i++) {
    const bits = load<u32>(ptr + (<usize>i << 2));
    h = (h ^ <u64>bits) * 1099511628211;
  }
  return h;
}

export function benchmark(): u64 {
  // 1. Precompute view-independent Transmittance & Multi-Scattering LUTs
  precomputeTransmittanceLUT();
  precomputeMultiScatterLUT();

  if (!selfCheck()) {
    return 0xDEAD0001;
  }

  let h: u64 = 14695981039346656037;
  h = hashFloatBuffer(h, TRANS_LUT, TRANS_W * TRANS_H * 4);
  h = hashFloatBuffer(h, MS_LUT, MS_W * MS_H * 4);

  // 2. Render 3 full-sky scenes across Sun elevations: High Noon, Golden Hour, Civil Twilight
  for (let scene: i32 = 0; scene < 3; scene++) {
    const elev: f32 = scene == 0 ? <f32>0.88 : (scene == 1 ? <f32>0.11 : <f32>-0.045);
    const camAlt: f32 = scene == 0 ? <f32>0.6 : (scene == 1 ? <f32>1.4 : <f32>3.2);
    const expVal: f32 = scene == 0 ? <f32>0.85 : (scene == 1 ? <f32>1.35 : <f32>3.4);

    const sunY = Mathf.sin(elev);
    const cosE = Mathf.cos(elev);
    const sunX = cosE * Mathf.cos(<f32>0.35);
    const sunZ = cosE * Mathf.sin(<f32>0.35);

    precomputeSkyViewLUT(camAlt, sunX, sunY, sunZ);
    if (scene == 1) {
      // Golden-hour horizon must be brighter than zenith in red channel
      sampleSkyView(<f32>1.0, <f32>0.03, <f32>0.0, CHECK_BUF);
      const horizR = load<f32>(CHECK_BUF + 0);
      sampleSkyView(<f32>0.0, <f32>1.0, <f32>0.0, CHECK_BUF);
      const zenR = load<f32>(CHECK_BUF + 0);
      if (isNaN(horizR) || isNaN(zenR) || horizR <= zenR) {
        return 0xDEAD0002;
      }
    }

    buildAerialPerspectiveVolume(camAlt, sunX, sunY, sunZ);
    renderSkyAndTerrainFrame(camAlt, sunX, sunY, sunZ, <f32>18.0, expVal);

    h = hashFloatBuffer(h, SKY_LUT, SKY_W * SKY_H * 4);
    h = hashFloatBuffer(h, FRAME_BUF, IMG_W * IMG_H);
  }

  return h;
}
