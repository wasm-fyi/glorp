const MOD = 16777213;
const bx = new Int32Array(112);
const by = new Int32Array(112);
const bw = new Int32Array(112);
const bh = new Int32Array(112);
const score = new Int32Array(112);
const order = new Int32Array(112);
const retained = new Int32Array(112);

function __workloadChecksum() {
  let digest = 17;
  for (let frame = 0; frame < 157; frame++) {
    for (let i = 0; i < 112; i++) {
      const m13 = i % 13;
      const d13 = (i / 13) | 0;
      bx[i] = ((m13 * 71 + frame * 17) % 190) + d13 * 2;
      by[i] = ((m13 * 29 + frame * 41) % 128) + d13 * 3;
      bw[i] = 17 + ((i * 11 + frame * 7) % 33);
      bh[i] = 15 + ((i * 13 + frame * 17) % 34);
      score[i] = 1 + ((i * 29 + frame * 31 + ((i / 11) | 0) * 19) % 1000);
      order[i] = i;
    }

    for (let i = 1; i < 112; i++) {
      const key = order[i];
      const keyScore = score[key];
      let j = i - 1;
      while (j >= 0) {
        const cur = order[j];
        const curScore = score[cur];
        if (curScore > keyScore || (curScore === keyScore && cur < key)) {
          break;
        }
        order[j + 1] = cur;
        j--;
      }
      order[j + 1] = key;
    }

    let retainedCount = 0;
    for (let k = 0; k < 112; k++) {
      const idx = order[k];
      const x = bx[idx];
      const y = by[idx];
      const w = bw[idx];
      const h = bh[idx];
      const x2 = x + w;
      const y2 = y + h;
      const areaA = w * h;
      let suppressed = 0;
      for (let r = 0; r < retainedCount; r++) {
        const c = retained[r];
        const cx = bx[c];
        const cy = by[c];
        const cw = bw[c];
        const ch = bh[c];
        const ix1 = x > cx ? x : cx;
        const ix2 = x2 < cx + cw ? x2 : cx + cw;
        const iw = ix2 - ix1;
        if (iw <= 0) continue;
        const iy1 = y > cy ? y : cy;
        const iy2 = y2 < cy + ch ? y2 : cy + ch;
        const ih = iy2 - iy1;
        if (ih <= 0) continue;
        const common = iw * ih;
        if (common * 7 > (areaA + cw * ch) * 2) {
          suppressed = 1;
          break;
        }
      }
      if (suppressed === 0) {
        retained[retainedCount++] = idx;
        digest = (digest * 31 + 3 * idx + 7 * score[idx]) % MOD;
      }
    }
  }
  return digest >>> 0;
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
