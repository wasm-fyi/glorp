const raster = new Int32Array(48 * 96);
const px = new Int32Array(12);
const py = new Int32Array(12);
const ex0 = new Int32Array(12);
const ey0 = new Int32Array(12);
const ex1 = new Int32Array(12);
const ey1 = new Int32Array(12);
const spanNum = new Int32Array(12);
const spanDen = new Int32Array(12);

function __workloadChecksum() {
  let checksum = 17;
  for (let asset = 0; asset < 31; asset++) {
    for (let y = 0; y < 48; y++) {
      const rowBase = y * 96;
      for (let x = 0; x < 96; x++) {
        raster[rowBase + x] = (3 * x + 7 * y + 13 * asset) % 53;
      }
    }
    for (let layer = 0; layer < 8; layer++) {
      const cx = 38 + ((7 * asset + 3 * layer) % 18);
      const cy = 18 + ((7 * asset + 5 * layer) % 12);
      const radius = 10 + ((11 * asset + 7 * layer) % 17);
      const inset = 4 + ((13 * asset + 2 * layer) % 8);
      const shoulder = ((2 * radius) / 3) | 0;

      px[0] = 2 * (cx - radius);   py[0] = 2 * (cy - 2);
      px[1] = 2 * (cx - inset);    py[1] = 2 * (cy - 4);
      px[2] = 2 * (cx - shoulder); py[2] = 2 * (cy - shoulder);
      px[3] = 2 * cx;              py[3] = 2 * (cy - inset);
      px[4] = 2 * (cx + shoulder); py[4] = 2 * (cy - shoulder);
      px[5] = 2 * (cx + inset);    py[5] = 2 * (cy - 3);
      px[6] = 2 * (cx + radius);   py[6] = 2 * cy;
      px[7] = 2 * (cx + inset);    py[7] = 2 * (cy + 3);
      px[8] = 2 * (cx + shoulder); py[8] = 2 * (cy + shoulder);
      px[9] = 2 * cx;              py[9] = 2 * (cy + inset);
      px[10] = 2 * (cx - shoulder); py[10] = 2 * (cy + shoulder);
      px[11] = 2 * (cx - inset);   py[11] = 2 * (cy + 4);

      for (let e = 0; e < 12; e++) {
        const next = e === 11 ? 0 : e + 1;
        if (py[e] <= py[next]) {
          ex0[e] = px[e]; ey0[e] = py[e];
          ex1[e] = px[next]; ey1[e] = py[next];
        } else {
          ex0[e] = px[next]; ey0[e] = py[next];
          ex1[e] = px[e]; ey1[e] = py[e];
        }
      }

      const opacity = 47 + ((5 * asset + 23 * layer) % 128);
      const invOpacity = 255 - opacity;
      const fgTerm = (64 + ((13 * asset + 31 * layer) % 192)) * opacity + 127;

      for (let row = 0; row < 48; row++) {
        const ordinate = row * 2 + 1;
        let spanCount = 0;
        for (let e = 0; e < 12; e++) {
          if (ey0[e] <= ordinate && ordinate < ey1[e]) {
            const dy = ey1[e] - ey0[e];
            spanNum[spanCount] = ex0[e] * dy + (ex1[e] - ex0[e]) * (ordinate - ey0[e]);
            spanDen[spanCount] = dy;
            spanCount++;
          }
        }
        if (spanCount === 0) continue;
        const rowBase = row * 96;
        for (let col = 0; col < 96; col++) {
          const xCenter = col * 2 + 1;
          let crossings = 0;
          for (let s = 0; s < spanCount; s++) {
            if (xCenter * spanDen[s] >= spanNum[s]) {
              crossings++;
            }
          }
          if ((crossings & 1) !== 0) {
            raster[rowBase + col] = ((raster[rowBase + col] * invOpacity + fgTerm) / 255) | 0;
          }
        }
      }
    }
    for (let i = 0; i < 48 * 96; i++) {
      checksum = (31 * checksum + raster[i] + (i % 17)) % 16777213;
    }
  }
  return checksum >>> 0;
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
