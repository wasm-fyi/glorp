const MOD = 16777213;
const W = 80;
const H = 70;
const N = W * H;

const mask = new Uint8Array(N);
const stack = new Int32Array(N);

function __workloadChecksum() {
  let digest = 17;
  for (let plate = 0; plate < 57; plate++) {
    let area = 0;
    for (let y = 0; y < H; y++) {
      const yTerm = ((y / 3) | 0) * 47;
      const rowOff = y * W;
      for (let x = 0; x < W; x++) {
        const cond1 = ((((x / 3) | 0) * 67 + yTerm + (((x * y) / 41) | 0) + plate * 71) % 193) < 113;
        const cond2 = (x + y + plate) % 67 !== 0;
        if (cond1 && cond2) {
          mask[rowOff + x] = 1;
          area++;
        } else {
          mask[rowOff + x] = 0;
        }
      }
    }
    let components = 0;
    for (let idx = 0; idx < N; idx++) {
      if (mask[idx] === 0) continue;
      mask[idx] = 0;
      let sp = 0;
      stack[sp++] = idx;
      let size = 0;
      while (sp > 0) {
        const cur = stack[--sp];
        size++;
        const u = cur % W;
        const v = (cur / W) | 0;
        if (u + 1 < W && mask[cur + 1] !== 0) {
          mask[cur + 1] = 0;
          stack[sp++] = cur + 1;
        }
        if (u > 0 && mask[cur - 1] !== 0) {
          mask[cur - 1] = 0;
          stack[sp++] = cur - 1;
        }
        if (v + 1 < H && mask[cur + W] !== 0) {
          mask[cur + W] = 0;
          stack[sp++] = cur + W;
        }
        if (v > 0 && mask[cur - W] !== 0) {
          mask[cur - W] = 0;
          stack[sp++] = cur - W;
        }
      }
      digest = (31 * digest + size * size + 3 * size) % MOD;
      components++;
    }
    digest = (31 * digest + 11 * area + components) % MOD;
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
