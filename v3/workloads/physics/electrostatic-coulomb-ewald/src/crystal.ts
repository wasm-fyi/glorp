import {
  CHARGE_PTR,
  POS_X_PTR,
  POS_Y_PTR,
  POS_Z_PTR,
  storeF64,
} from "./arena";

export class CrystalBox {
  n: i32;
  boxL: f64;
  nearestDist: f64;
  constructor(n: i32, boxL: f64, nearestDist: f64) {
    this.n = n;
    this.boxL = boxL;
    this.nearestDist = nearestDist;
  }
}

function lcgNext(s: u64): u64 {
  return s * 6364136223846793005 + 1442695040888963407;
}

/**
 * Builds an NxNxN NaCl rock-salt supercell (8 ions per conventional cell).
 * Nearest-neighbor distance r0 = a / 2.
 */
export function buildNaClCrystal(nx: i32, a: f64, thermalAmp: f64, seedIn: u64): CrystalBox {
  const halfA = 0.5 * a;
  let idx: i32 = 0;
  let rng = seedIn;
  const boxL = <f64>nx * a;

  for (let ix: i32 = 0; ix < nx; ix++) {
    for (let iy: i32 = 0; iy < nx; iy++) {
      for (let iz: i32 = 0; iz < nx; iz++) {
        // 8-atom conventional rock-salt basis
        for (let bx: i32 = 0; bx < 2; bx++) {
          for (let by: i32 = 0; by < 2; by++) {
            for (let bz: i32 = 0; bz < 2; bz++) {
              let x = (<f64>ix + 0.5 * <f64>bx) * a;
              let y = (<f64>iy + 0.5 * <f64>by) * a;
              let z = (<f64>iz + 0.5 * <f64>bz) * a;
              if (thermalAmp > 0.0) {
                rng = lcgNext(rng);
                const ux = <f64>((rng >> 11) & 0x1FFFFFFFFFFFFF) / 9007199254740992.0 - 0.5;
                rng = lcgNext(rng);
                const uy = <f64>((rng >> 11) & 0x1FFFFFFFFFFFFF) / 9007199254740992.0 - 0.5;
                rng = lcgNext(rng);
                const uz = <f64>((rng >> 11) & 0x1FFFFFFFFFFFFF) / 9007199254740992.0 - 0.5;
                x += ux * thermalAmp;
                y += uy * thermalAmp;
                z += uz * thermalAmp;
              }
              const q: f64 = ((bx + by + bz) & 1) == 0 ? 1.0 : -1.0;
              storeF64(POS_X_PTR, idx, x);
              storeF64(POS_Y_PTR, idx, y);
              storeF64(POS_Z_PTR, idx, z);
              storeF64(CHARGE_PTR, idx, q);
              idx++;
            }
          }
        }
      }
    }
  }
  return new CrystalBox(idx, boxL, halfA);
}

/**
 * Builds an NxNxN CsCl body-centered cubic ionic crystal (2 ions per cell).
 * Nearest-neighbor distance r0 = sqrt(3)/2 * a.
 */
export function buildCsClCrystal(nx: i32, a: f64): CrystalBox {
  let idx: i32 = 0;
  const boxL = <f64>nx * a;
  for (let ix: i32 = 0; ix < nx; ix++) {
    for (let iy: i32 = 0; iy < nx; iy++) {
      for (let iz: i32 = 0; iz < nx; iz++) {
        storeF64(POS_X_PTR, idx, <f64>ix * a);
        storeF64(POS_Y_PTR, idx, <f64>iy * a);
        storeF64(POS_Z_PTR, idx, <f64>iz * a);
        storeF64(CHARGE_PTR, idx, 1.0);
        idx++;

        storeF64(POS_X_PTR, idx, (<f64>ix + 0.5) * a);
        storeF64(POS_Y_PTR, idx, (<f64>iy + 0.5) * a);
        storeF64(POS_Z_PTR, idx, (<f64>iz + 0.5) * a);
        storeF64(CHARGE_PTR, idx, -1.0);
        idx++;
      }
    }
  }
  return new CrystalBox(idx, boxL, 0.5 * Math.sqrt(3.0) * a);
}

/**
 * Builds an NxNxN CaF2 fluorite supercell (12 ions per conventional cell: 4 Ca2+, 8 F-).
 */
export function buildCaF2Crystal(nx: i32, a: f64): CrystalBox {
  let idx: i32 = 0;
  const boxL = <f64>nx * a;

  const fccX: StaticArray<f64> = [0.0, 0.0, 0.5, 0.5];
  const fccY: StaticArray<f64> = [0.0, 0.5, 0.0, 0.5];
  const fccZ: StaticArray<f64> = [0.0, 0.5, 0.5, 0.0];

  for (let ix: i32 = 0; ix < nx; ix++) {
    for (let iy: i32 = 0; iy < nx; iy++) {
      for (let iz: i32 = 0; iz < nx; iz++) {
        // 4 Ca2+ on FCC sublattice
        for (let b: i32 = 0; b < 4; b++) {
          storeF64(POS_X_PTR, idx, (<f64>ix + unchecked(fccX[b])) * a);
          storeF64(POS_Y_PTR, idx, (<f64>iy + unchecked(fccY[b])) * a);
          storeF64(POS_Z_PTR, idx, (<f64>iz + unchecked(fccZ[b])) * a);
          storeF64(CHARGE_PTR, idx, 2.0);
          idx++;
        }
        // 8 F- on tetrahedral sites (0.25/0.75)^3
        for (let sx: i32 = 0; sx < 2; sx++) {
          for (let sy: i32 = 0; sy < 2; sy++) {
            for (let sz: i32 = 0; sz < 2; sz++) {
              storeF64(POS_X_PTR, idx, (<f64>ix + 0.25 + 0.5 * <f64>sx) * a);
              storeF64(POS_Y_PTR, idx, (<f64>iy + 0.25 + 0.5 * <f64>sy) * a);
              storeF64(POS_Z_PTR, idx, (<f64>iz + 0.25 + 0.5 * <f64>sz) * a);
              storeF64(CHARGE_PTR, idx, -1.0);
              idx++;
            }
          }
        }
      }
    }
  }
  return new CrystalBox(idx, boxL, 0.25 * Math.sqrt(3.0) * a);
}
