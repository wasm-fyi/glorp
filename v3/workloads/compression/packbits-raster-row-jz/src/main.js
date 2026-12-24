const pixels = new Int32Array(510);

function __workloadChecksum() {
  let digest = 17;
  for (let row = 0; row < 131; row++) {
    const rowDiv9 = (row / 9) | 0;
    for (let pixel = 0; pixel < 510; pixel++) {
      const band = (((pixel / 37) | 0) + row * 3) % 7;
      pixels[pixel] =
        (band < 4 ? band * 39 + rowDiv9 : pixel * 13 + row * 29 + ((pixel / 3) | 0)) & 255;
    }
    let encoded = 0;
    let literals = 0;
    let i = 0;
    while (i < 510) {
      const val = pixels[i];
      let j = i + 1;
      while (j < 510 && pixels[j] === val) {
        j++;
      }
      let count = j - i;
      i = j;
      if (count >= 3) {
        encoded += literals + ((literals + 127) >> 7);
        literals = 0;
        while (count >= 128) {
          encoded += 2;
          count -= 128;
        }
        if (count >= 3) {
          encoded += 2;
        } else {
          literals += count;
        }
      } else {
        literals += count;
      }
    }
    encoded += literals + ((literals + 127) >> 7);
    for (let index = 0; index < 510; index++) {
      digest = (digest * 31 + pixels[index] + (index % 17)) % 16777213;
    }
    digest = (digest * 31 + encoded * 7 + 510) % 16777213;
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
