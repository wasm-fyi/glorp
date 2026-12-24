function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Locates shortest keyword-multiset windows in classified document blocks with streaming frequency updates.
const terms = new Int32Array(new ArrayBuffer(4 * 2048), 0, 2048)
const required = new Int32Array(new ArrayBuffer(4 * 64), 0, 64)
const seen = new Int32Array(new ArrayBuffer(4 * 64), 0, 64)

function __workloadChecksum() {
  let digest = 17
  let volume = 0
  while (volume < 26) {
    let pos = 0
    while (pos < 2048) {
      terms[pos] = (pos * 23 + quot(pos, 11) * 73 + volume * 19 + quot(pos, 91) * volume) % 64
      pos = pos + 1
    }
    let request = 0
    while (request < 80) {
      let term = 0
      while (term < 64) {
        required[term] = 0
        seen[term] = 0
        term = term + 1
      }
      let remaining = 5 + request % 11
      let size = remaining
      let keyword = 0
      while (keyword < size) {
        term = (request * 137 + keyword * 71 + quot(keyword, 3) * 31 + volume * 97) % 64
        required[term] = required[term] + 1
        keyword = keyword + 1
      }
      let left = 0
      let right = 0
      let best = 2049
      let earliest = 2048
      while (right < 2048) {
        term = terms[right]
        if (seen[term] < required[term]) {
          remaining = remaining - 1
        }
        seen[term] = seen[term] + 1
        while (remaining == 0) {
          let length = right - left + 1
          if (length < best) {
            best = length
            earliest = left
          }
          term = terms[left]
          seen[term] = seen[term] - 1
          if (seen[term] < required[term]) {
            remaining = remaining + 1
          }
          left = left + 1
        }
        right = right + 1
      }
      digest = mix(digest, earliest)
      digest = mix(digest, best)
      request = request + 1
    }
    volume = volume + 1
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
