import "./abort";
import { initCloth, NUM_VERTS, POS_X, POS_Y, POS_Z, VEL_X, VEL_Y, VEL_Z } from "./cloth";
import { measureMaxStretch, stepClothFrame } from "./solver";

export function benchmark(): u64 {
  initCloth();

  const frameDt: f32 = 1.0 / 60.0;
  for (let f: i32 = 0; f < 80; f++) {
    stepClothFrame(f, frameDt, 6);
  }

  // Self-check: stiff XPBD warp stretch must stay bounded (< 4%) and positions finite
  const maxStretch = measureMaxStretch();
  if (isNaN(maxStretch) || maxStretch > 0.04) {
    return 0xDEAD0001;
  }

  // FNV-1a 64-bit digest over all vertex positions and velocities
  let h: u64 = 14695981039346656037;
  for (let i: i32 = 0; i < NUM_VERTS; i++) {
    const off = <usize>i << 2;
    h = (h ^ <u64>load<u32>(POS_X + off)) * 1099511628211;
    h = (h ^ <u64>load<u32>(POS_Y + off)) * 1099511628211;
    h = (h ^ <u64>load<u32>(POS_Z + off)) * 1099511628211;
    h = (h ^ <u64>load<u32>(VEL_X + off)) * 1099511628211;
    h = (h ^ <u64>load<u32>(VEL_Y + off)) * 1099511628211;
    h = (h ^ <u64>load<u32>(VEL_Z + off)) * 1099511628211;
  }
  return h;
}
