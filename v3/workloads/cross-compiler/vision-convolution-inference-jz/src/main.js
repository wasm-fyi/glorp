function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Runs a quantized vision layer with grouped convolution, bias, activation and spatial max pooling.
const pixels = new Int32Array(new ArrayBuffer(4 * 1728), 0, 1728)
const weights = new Int32Array(new ArrayBuffer(4 * 162), 0, 162)
const features = new Int32Array(new ArrayBuffer(4 * 2904), 0, 2904)

function __workloadChecksum() {
  let digest = 17
  let image_id = 0
  while (image_id < 24) {
    let pos = 0
    while (pos < 1728) {
      let channel = pos % 3
      let x = quot(pos, 3) % 24
      let y = quot(pos, 72)
      pixels[pos] = (x * 71 + y * 43 + quot(x, 7) * quot(y, 5) * 11 + image_id * 37 + channel * 53) % 127 - 63
      pos = pos + 1
    }
    pos = 0
    while (pos < 162) {
      weights[pos] = (pos * 19 + image_id * 3 + quot(pos, 17) * 7) % 17 - 8
      pos = pos + 1
    }
    let y = 0
    while (y < 22) {
      let x = 0
      while (x < 22) {
        let output_channel = 0
        while (output_channel < 6) {
          let sum = (output_channel * 71 + image_id * 31) % 256 - 128
          let channel = 0
          while (channel < 3) {
            if (channel % 2 == output_channel % 2) {
              let index = 0
              while (index < 9) {
                let source_pos = (y + quot(index, 3)) * 72 + (x + index % 3) * 3 + channel
                let filter_pos = output_channel * 27 + channel * 9 + index
                sum = sum + pixels[source_pos] * weights[filter_pos]
                index = index + 1
              }
            }
            channel = channel + 1
          }
          sum = quot(sum, 16)
          if (sum < 0) {
            sum = 0
          }
          if (sum > 255) {
            sum = 255
          }
          features[(y * 22 + x) * 6 + output_channel] = sum
          output_channel = output_channel + 1
        }
        x = x + 1
      }
      y = y + 1
    }
    y = 0
    while (y < 22) {
      let x = 0
      while (x < 22) {
        let channel = 0
        while (channel < 6) {
          let p = (y * 22 + x) * 6 + channel
          let value = features[p]
          if (features[p + 6] > value) {
            value = features[p + 6]
          }
          if (features[p + 132] > value) {
            value = features[p + 132]
          }
          if (features[p + 138] > value) {
            value = features[p + 138]
          }
          digest = mix(digest, value)
          channel = channel + 1
        }
        x = x + 2
      }
      y = y + 2
    }
    image_id = image_id + 1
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
