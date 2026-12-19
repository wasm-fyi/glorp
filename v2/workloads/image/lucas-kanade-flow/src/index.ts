import "./abort";
import { detectShiTomasiCorners } from "./features";
import { trackKeypointsPyramidalLK } from "./lk_tracker";
import {
  gradAx_ptr,
  gradAy_ptr,
  gradBx_ptr,
  gradBy_ptr,
  kpU_ptr,
  kpV_ptr,
  kpValid_ptr,
  kpX_ptr,
  kpY_ptr,
  loadF32,
  loadI32,
  pyrA_ptr,
  pyrB_ptr,
} from "./memory_layout";
import { buildPyramidAndGradients } from "./pyramid";
import { synthesizeFramePair, trueMotionU, trueMotionV } from "./scene";

@inline
function fnv1a64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

export function benchmark(): u64 {
  let hash: u64 = 14695981039346656037;

  for (let variant: i32 = 0; variant < 2; variant++) {
    synthesizeFramePair(variant);
    buildPyramidAndGradients(pyrA_ptr, gradAx_ptr, gradAy_ptr);
    buildPyramidAndGradients(pyrB_ptr, gradBx_ptr, gradBy_ptr);

    const kpCount = detectShiTomasiCorners();
    const validCount = trackKeypointsPyramidalLK(kpCount);

    hash = fnv1a64(hash, <u64>kpCount);
    hash = fnv1a64(hash, <u64>validCount);

    let epeSum: f32 = 0.0;
    for (let i: i32 = 0; i < kpCount; i++) {
      const valid = loadI32(kpValid_ptr, i);
      hash = fnv1a64(hash, <u64>valid);
      if (valid == 0) continue;

      const x = loadF32(kpX_ptr, i);
      const y = loadF32(kpY_ptr, i);
      const u = loadF32(kpU_ptr, i);
      const v = loadF32(kpV_ptr, i);

      // Quantize flow vectors using SIMD128 saturating f32->i32
      const vec = f32x4.replace_lane(
        f32x4.replace_lane(
          f32x4.replace_lane(f32x4.splat(y * 64.0), 0, x * 64.0),
          2, u * 4096.0
        ),
        3, v * 4096.0
      );
      const qv = i32x4.trunc_sat_f32x4_s(vec);

      hash = fnv1a64(hash, <u64><u32>i32x4.extract_lane(qv, 0));
      hash = fnv1a64(hash, <u64><u32>i32x4.extract_lane(qv, 1));
      hash = fnv1a64(hash, <u64><u32>i32x4.extract_lane(qv, 2));
      hash = fnv1a64(hash, <u64><u32>i32x4.extract_lane(qv, 3));

      const du = u - trueMotionU(x, y, variant);
      const dv = v - trueMotionV(x, y, variant);
      epeSum += Mathf.sqrt(du * du + dv * dv);
    }

    const epeQ = <u64><u32><i32>(epeSum * 1000.0);
    hash = fnv1a64(hash, epeQ);
  }

  return hash;
}
