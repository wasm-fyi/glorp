const drawing = new Uint8Array(360);
const output = new Uint8Array(460);

function __workloadChecksum() {
  let digest = 17;
  for (let page = 0; page < 253; page++) {
    const length = 39 + (page * 71 + ((page / 7) | 0) * 29) % 319;
    for (let i = 0; i < length; i++) {
      const grp = i >> 2;
      if ((grp + page * 3) % 11 < 2) {
        drawing[i] = 0;
      } else {
        drawing[i] = (i * 19 + page * 11 + grp * 31) & 255;
      }
    }
    let outLen = 0;
    let i = 0;
    const fullEnd = length & ~3;
    while (i < fullEnd) {
      const b0 = drawing[i];
      const b1 = drawing[i + 1];
      const b2 = drawing[i + 2];
      const b3 = drawing[i + 3];
      i += 4;
      if ((b0 | b1 | b2 | b3) === 0) {
        output[outLen++] = 122;
      } else {
        let w = b0 * 16777216 + b1 * 65536 + b2 * 256 + b3;
        let q = Math.floor(w / 85);
        const c4 = w - q * 85;
        w = q;
        q = Math.floor(w / 85);
        const c3 = w - q * 85;
        w = q;
        q = Math.floor(w / 85);
        const c2 = w - q * 85;
        w = q;
        q = Math.floor(w / 85);
        const c1 = w - q * 85;
        const c0 = q;
        output[outLen++] = 33 + c0;
        output[outLen++] = 33 + c1;
        output[outLen++] = 33 + c2;
        output[outLen++] = 33 + c3;
        output[outLen++] = 33 + c4;
      }
    }
    const rem = length - fullEnd;
    if (rem > 0) {
      const b0 = drawing[fullEnd];
      const b1 = rem > 1 ? drawing[fullEnd + 1] : 0;
      const b2 = rem > 2 ? drawing[fullEnd + 2] : 0;
      let w = b0 * 16777216 + b1 * 65536 + b2 * 256;
      let q = Math.floor(w / 85);
      w = q;
      q = Math.floor(w / 85);
      const c3 = w - q * 85;
      w = q;
      q = Math.floor(w / 85);
      const c2 = w - q * 85;
      w = q;
      q = Math.floor(w / 85);
      const c1 = w - q * 85;
      const c0 = q;
      output[outLen++] = 33 + c0;
      output[outLen++] = 33 + c1;
      if (rem >= 2) output[outLen++] = 33 + c2;
      if (rem >= 3) output[outLen++] = 33 + c3;
    }
    for (let pos = 0; pos < outLen; pos++) {
      digest = (digest * 31 + output[pos] + pos % 17) % 16777213;
    }
    digest = (digest * 31 + outLen) % 16777213;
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
