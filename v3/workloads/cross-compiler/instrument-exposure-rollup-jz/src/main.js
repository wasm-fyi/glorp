function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Accumulates optical exposure and saturation counts over masked tiles from a bank of inspection sensors.
const luminance = new Int32Array(new ArrayBuffer(4 * 20480), 0, 20480)
const usable = new Int32Array(new ArrayBuffer(4 * 20480), 0, 20480)
const tile_exposure = new Int32Array(new ArrayBuffer(4 * 80), 0, 80)
const tile_saturation = new Int32Array(new ArrayBuffer(4 * 80), 0, 80)

function __workloadChecksum() {
  let digest = 17
  let frame = 0
  while (frame < 18) {
    let i = 0
    while (i < 20480) {
      let x = i % 160
      let y = quot(i, 160)
      luminance[i] = (x * 31 + y * 19 + x * y * 13 + quot(x, 17) * frame * 47) % 1024
      let mask_value = 1
      if ((x * 11 + y * 17 + frame * 31) % 73 < 7) {
        mask_value = 0
      }
      usable[i] = mask_value
      i = i + 1
    }
    i = 0
    while (i < 80) {
      tile_exposure[i] = 0
      tile_saturation[i] = 0
      i = i + 1
    }
    i = 0
    while (i < 20480) {
      let x = i % 160
      let y = quot(i, 160)
      let tile = quot(x, 16) + 10 * quot(y, 16)
      let reading = luminance[i]
      tile_exposure[tile] = tile_exposure[tile] + reading * usable[i]
      if (reading >= 984 && usable[i] > 0) {
        tile_saturation[tile] = tile_saturation[tile] + 1
      }
      i = i + 1
    }
    i = 0
    while (i < 80) {
      digest = mix(digest, tile_exposure[i])
      digest = mix(digest, tile_saturation[i])
      i = i + 1
    }
    frame = frame + 1
  }
  return digest
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
