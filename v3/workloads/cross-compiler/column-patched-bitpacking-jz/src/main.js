const inputValues = new Int32Array(2048);
const fullWidth = new Int32Array(33);
const packedBytes = new Int32Array(4096);
const patches = new Int32Array(2048);
const patchSignatures = new Int32Array(2048);

function __workloadChecksum() {
  let digest = 17;
  for (let page = 0; page < 32; page++) {
    for (let pos = 0; pos < 2048; pos++) {
      let value =
        (pos * 73 + page * 97 + ((pos / 31) | 0) * 191) %
        (31 + 29 * (((pos >> 7) + page) % 13));
      if ((pos * 31 + page * 13) % 97 < 4) {
        value = value + 5300 + (pos * 131 + page * 173) % 32768;
      }
      inputValues[pos] = value;
    }
    let used = 0;
    let totalWidth = 0;
    let writeIndex = 0;
    let accumulator = 0;
    let factor = 1;
    for (let blockId = 0; blockId < 32; blockId++) {
      const index = blockId * 64;
      let width = 0;
      let power = 1;
      let more = 1;
      while (more > 0) {
        let spikes = 0;
        for (let sample = 0; sample < 64; sample++) {
          if (inputValues[index + sample] >= power) {
            spikes += 1;
          }
        }
        if (spikes <= 8) {
          more = 0;
        } else {
          width += 1;
          power <<= 1;
        }
      }
      fullWidth[blockId] = power;
      totalWidth += 64 * width;
      for (let sample = 0; sample < 64; sample++) {
        const value = inputValues[index + sample];
        accumulator += (value % power) * factor;
        factor *= power;
        while (factor >= 256) {
          packedBytes[writeIndex] = accumulator & 255;
          accumulator = (accumulator / 256) | 0;
          factor = (factor / 256) | 0;
          writeIndex += 1;
        }
        if (value >= power) {
          patches[used] = value;
          patchSignatures[used] = index + sample;
          used += 1;
        }
      }
    }
    if (factor > 1) {
      packedBytes[writeIndex] = accumulator;
    }
    digest = (digest * 31 + totalWidth) % 16777213;
    digest = (digest * 31 + used) % 16777213;
    let nextPatch = 0;
    let readIndex = 0;
    accumulator = 0;
    factor = 1;
    for (let pos = 0; pos < 2048; pos++) {
      const power = fullWidth[pos >> 6];
      while (factor < power) {
        accumulator += packedBytes[readIndex] * factor;
        factor *= 256;
        readIndex += 1;
      }
      let value = accumulator % power;
      accumulator = (accumulator / power) | 0;
      factor = (factor / power) | 0;
      if (nextPatch < used && patchSignatures[nextPatch] === pos) {
        value = patches[nextPatch];
        nextPatch += 1;
      }
      digest = (digest * 31 + value) % 16777213;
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
