import { WIDTH, HEIGHT } from "./edge";

export const BLEND_SRC_OVER: i32 = 0;
export const BLEND_MULTIPLY: i32 = 1;
export const BLEND_SCREEN: i32 = 2;

export const FRAMEBUF: usize = memory.data(WIDTH * HEIGHT * 4);

export function clearFramebuffer(r: u8, g: u8, b: u8, a: u8): void {
  const px: u32 = (<u32>r) | (<u32>g << 8) | (<u32>b << 16) | (<u32>a << 24);
  const v = i32x4.splat(<i32>px);
  const end = FRAMEBUF + <usize>(WIDTH * HEIGHT * 4);
  for (let p = FRAMEBUF; p < end; p += 16) {
    v128.store(p, v);
  }
}

export function blendSpanSimd(
  y: i32,
  alphaRowPtr: usize,
  sr: u8,
  sg: u8,
  sb: u8,
  sa: u8,
  mode: i32
): void {
  const rowBase = FRAMEBUF + <usize>(y * WIDTH * 4);
  const srcR = i16x8.splat(<i16>sr);
  const srcG = i16x8.splat(<i16>sg);
  const srcB = i16x8.splat(<i16>sb);
  const c255 = i16x8.splat(255);
  const c128 = i16x8.splat(128);
  const sa16 = <i16>sa;

  for (let x: i32 = 0; x < WIDTH; x += 4) {
    const cov0 = <i16>load<u8>(alphaRowPtr + <usize>x);
    const cov1 = <i16>load<u8>(alphaRowPtr + <usize>(x + 1));
    const cov2 = <i16>load<u8>(alphaRowPtr + <usize>(x + 2));
    const cov3 = <i16>load<u8>(alphaRowPtr + <usize>(x + 3));
    if ((cov0 | cov1 | cov2 | cov3) == 0) continue;

    // Effective alpha = (cov * sa + 127) / 255
    const a0 = <i16>(((<i32>cov0 * <i32>sa16) + 127) / 255);
    const a1 = <i16>(((<i32>cov1 * <i32>sa16) + 127) / 255);
    const a2 = <i16>(((<i32>cov2 * <i32>sa16) + 127) / 255);
    const a3 = <i16>(((<i32>cov3 * <i32>sa16) + 127) / 255);

    const p = rowBase + <usize>(x << 2);
    const dv = v128.load(p);
    const dLo = i16x8.extend_low_i8x16_u(dv);
    const dHi = i16x8.extend_high_i8x16_u(dv);

    // Gather 4 pixels' R, G, B lanes into low 4 i16 lanes
    const dr = i16x8.shuffle(dLo, dHi, 0, 4, 8, 12, 0, 0, 0, 0);
    const dg = i16x8.shuffle(dLo, dHi, 1, 5, 9, 13, 0, 0, 0, 0);
    const db = i16x8.shuffle(dLo, dHi, 2, 6, 10, 14, 0, 0, 0, 0);

    let effR = srcR;
    let effG = srcG;
    let effB = srcB;
    if (mode == BLEND_MULTIPLY) {
      const mr = i16x8.mul(srcR, dr);
      const mg = i16x8.mul(srcG, dg);
      const mb = i16x8.mul(srcB, db);
      effR = i16x8.shr_u(i16x8.add(i16x8.add(mr, c128), i16x8.shr_u(mr, 8)), 8);
      effG = i16x8.shr_u(i16x8.add(i16x8.add(mg, c128), i16x8.shr_u(mg, 8)), 8);
      effB = i16x8.shr_u(i16x8.add(i16x8.add(mb, c128), i16x8.shr_u(mb, 8)), 8);
    } else if (mode == BLEND_SCREEN) {
      const invDr = i16x8.sub(c255, dr);
      const invDg = i16x8.sub(c255, dg);
      const invDb = i16x8.sub(c255, db);
      const mr = i16x8.mul(i16x8.sub(c255, srcR), invDr);
      const mg = i16x8.mul(i16x8.sub(c255, srcG), invDg);
      const mb = i16x8.mul(i16x8.sub(c255, srcB), invDb);
      effR = i16x8.sub(c255, i16x8.shr_u(i16x8.add(i16x8.add(mr, c128), i16x8.shr_u(mr, 8)), 8));
      effG = i16x8.sub(c255, i16x8.shr_u(i16x8.add(i16x8.add(mg, c128), i16x8.shr_u(mg, 8)), 8));
      effB = i16x8.sub(c255, i16x8.shr_u(i16x8.add(i16x8.add(mb, c128), i16x8.shr_u(mb, 8)), 8));
    }

    const av = i16x8(a0, a1, a2, a3, 0, 0, 0, 0);
    const invA = i16x8.sub(c255, av);

    const rr = i16x8.add(i16x8.mul(effR, av), i16x8.mul(dr, invA));
    const gg = i16x8.add(i16x8.mul(effG, av), i16x8.mul(dg, invA));
    const bb = i16x8.add(i16x8.mul(effB, av), i16x8.mul(db, invA));

    const outR = i16x8.shr_u(i16x8.add(i16x8.add(rr, c128), i16x8.shr_u(rr, 8)), 8);
    const outG = i16x8.shr_u(i16x8.add(i16x8.add(gg, c128), i16x8.shr_u(gg, 8)), 8);
    const outB = i16x8.shr_u(i16x8.add(i16x8.add(bb, c128), i16x8.shr_u(bb, 8)), 8);

    const rg = i16x8.shuffle(outR, outG, 0, 8, 1, 9, 2, 10, 3, 11);
    const ba = i16x8.shuffle(outB, c255, 0, 8, 1, 9, 2, 10, 3, 11);
    const px01 = i16x8.shuffle(rg, ba, 0, 1, 8, 9, 2, 3, 10, 11);
    const px23 = i16x8.shuffle(rg, ba, 4, 5, 12, 13, 6, 7, 14, 15);
    v128.store(p, i8x16.narrow_i16x8_u(px01, px23));
  }
}
