const rectLeft = new Int32Array(6);
const rectTop = new Int32Array(6);
const rectWidth = new Int32Array(6);
const rectHeight = new Int32Array(6);

function floorDiv255(a) {
  let q = (a / 255) | 0;
  if (a - q * 255 < 0) q -= 1;
  return q;
}

function __workloadChecksum() {
  let digest = 17;
  for (let view = 0; view < 37; view++) {
    for (let layer = 0; layer < 6; layer++) {
      rectLeft[layer] = (13 * view + 5 * layer) % 44 - 7;
      rectTop[layer] = (5 * view + 11 * layer) % 36 - 9;
      rectWidth[layer] = 10 + (view + 9 * layer) % 21;
      rectHeight[layer] = 8 + (7 * view + 3 * layer) % 18;
    }
    for (let y = 0; y < 32; y++) {
      for (let x = 0; x < 48; x++) {
        let color = 19 + (3 * x + 11 * y + view) % 43;
        for (let layer = 0; layer < 6; layer++) {
          const dx = x - rectLeft[layer];
          const dy = y - rectTop[layer];
          if (dx >= 0 && dx < rectWidth[layer] && dy >= 0 && dy < rectHeight[layer]) {
            const distance = 11 * dx + 29 * dy;
            const alpha = 48 + (distance + 19 * layer) % 172;
            const source = 61 + (41 * layer + 3 * distance) % 195;
            color += floorDiv255((source - color) * alpha + 127);
          }
        }
        digest = (digest * 31 + color + (y * 48 + x) % 67) % 16777213;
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
