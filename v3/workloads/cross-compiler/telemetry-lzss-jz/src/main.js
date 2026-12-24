// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Greedy LZSS over a 256-byte window with 4..31 byte overlapping matches.
const input = new Int32Array(new ArrayBuffer(4 * 4096), 0, 4096)
const output = new Int32Array(new ArrayBuffer(4 * 4096), 0, 4096)
const tokens = new Int32Array(new ArrayBuffer(4 * 8192), 0, 8192)

function __workloadChecksum() {
  let digest = 17
  let batch = 0
  while (batch < 10) {
    let i = 0
    while (i < 4096) {
      let channel = (Math.trunc(i/19)) % 6
      input[i] = ((i % 19) * 59 + channel * 41 + batch) % 251
      if (i % 277 < 11) {
        input[i] = (i * 199 + batch * 143) % 251
      }
      i = i + 1
    }
    i = 0
    let used = 0
    while (i < 4096) {
      let best = 3
      let offset = 0
      let distance = 1
      while (distance <= 256 && distance <= i) {
        if (input[i - distance] == input[i]) {
          let length = 1
          while (length < 31 && i + length < 4096 && input[i + length - distance] == input[i + length]) {
            length = length + 1
          }
          if (length > best) {
            best = length
            offset = distance
          }
        }
        distance = distance + 1
      }
      if (offset == 0) {
        tokens[used] = input[i]
        used = used + 1
        i = i + 1
      } else {
        tokens[used] = 256 + best
        tokens[used + 1] = offset
        used = used + 2
        i = i + best
      }
    }
    let pos = 0
    i = 0
    while (i < used) {
      let token = tokens[i]
      digest = mix(digest, token)
      i = i + 1
      if (token < 256) {
        output[pos] = token
        pos = pos + 1
      } else {
        let distance = tokens[i]
        digest = mix(digest, distance)
        i = i + 1
        let left = token - 256
        while (left > 0) {
          output[pos] = output[pos - distance]
          pos = pos + 1
          left = left - 1
        }
      }
    }
    if (pos != 4096) {
      return -1
    }
    i = 0
    while (i < pos) {
      if (output[i] != input[i]) {
        return -1
      }
      digest = mix(digest, output[i])
      i = i + 1
    }
    batch = batch + 1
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
