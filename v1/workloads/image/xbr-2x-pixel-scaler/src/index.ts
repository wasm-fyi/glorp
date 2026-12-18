import { DST_PTR, MAX_H, MAX_W, SRC_PTR, scaleXbr2x } from "./xbr2x";

function synthPixelArt(variant: i32): void {
  const bg: u32 = variant == 0 ? 0xff1e2436 : 0xff281a2e;
  const edge: u32 = 0xff0d0f18;
  const gold: u32 = 0xfff5c242;
  const steel: u32 = 0xffb8d4ec;
  const ruby: u32 = 0xffe44658;
  const emerald: u32 = 0xff3ed488;

  for (let y: i32 = 0; y < MAX_H; y++) {
    for (let x: i32 = 0; x < MAX_W; x++) {
      let col: u32 = bg;

      // Diagonal shield / sword outlines (prime test case for xBR 45-deg & 26.5-deg edges)
      const diag = x - y;
      const anti = x + y - (MAX_W - 1);
      if (variant == 0) {
        if (diag >= -2 && diag <= 2) {
          col = (diag == -2 || diag == 2) ? edge : steel;
        }
        if (anti >= -3 && anti <= 3 && x > 14 && x < 50) {
          col = (anti == -3 || anti == 3) ? edge : gold;
        }
        // Pixel circle emblem
        const dx = x - 48;
        const dy = y - 16;
        const r2 = dx * dx + dy * dy;
        if (r2 <= 100) {
          col = r2 >= 72 ? edge : ruby;
        }
      } else {
        // Stepped 2:1 slope roof + isometric diamond + 1px border
        const slope = y - ((x >> 1) + 8);
        if (slope >= -1 && slope <= 1) {
          col = edge;
        } else if (slope > 1 && slope < 18 && x >= 10 && x < 54) {
          col = ((x + y) & 1) == 0 ? emerald : gold;
        }
        const manh = (x > 32 ? x - 32 : 32 - x) + (y > 44 ? y - 44 : 44 - y);
        if (manh == 12) {
          col = edge;
        } else if (manh < 12) {
          col = manh < 6 ? ruby : steel;
        }
      }

      store<u32>(SRC_PTR + <usize>((y * MAX_W + x) << 2), col);
    }
  }
}

export function benchmark(): u64 {
  let h: u64 = 14695981039346656037;
  const totalOut = (MAX_W * 2) * (MAX_H * 2);

  for (let v: i32 = 0; v < 2; v++) {
    synthPixelArt(v);
    const edges = scaleXbr2x(MAX_W, MAX_H);
    h = (h ^ <u64>edges) * 1099511628211;

    for (let i: i32 = 0; i < totalOut; i++) {
      const px = load<u32>(DST_PTR + <usize>(i << 2));
      h = (h ^ <u64>px) * 1099511628211;
    }
  }

  return h;
}
