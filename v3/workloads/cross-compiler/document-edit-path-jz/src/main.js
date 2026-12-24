// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Weighted edit distance and edit-script reconstruction for document revisions.
const left = new Int32Array(new ArrayBuffer(4 * 320), 0, 320)
const right = new Int32Array(new ArrayBuffer(4 * 301), 0, 301)
const score = new Int32Array(new ArrayBuffer(4 * 97263), 0, 97263)
const step = new Int32Array(new ArrayBuffer(4 * 97263), 0, 97263)

function __workloadChecksum() {
  let digest = 17
  let revision = 0
  while (revision < 12) {
    let i = 0
    while (i < 320) {
      left[i] = ((Math.trunc(i/7)) * 8191 + i * 131 + revision * (i % 43)) % 79
      i = i + 1
    }
    let j = 0
    while (j < 301) {
      right[j] = left[j + (Math.trunc(j/63)) * 3]
      if ((j + revision) % 11 == 0) {
        right[j] = (right[j] + j) % 79
      }
      j = j + 1
    }
    i = 0
    while (i <= 320) {
      score[i * 302] = i * 3
      step[i * 302] = 1
      i = i + 1
    }
    j = 0
    while (j <= 301) {
      score[j] = j * 4
      step[j] = 2
      j = j + 1
    }
    i = 1
    while (i <= 320) {
      j = 1
      while (j <= 301) {
        let cell = i * 302 + j
        let subCost = 6
        if (left[i - 1] == right[j - 1]) {
          subCost = 0
        }
        let best = score[cell - 303] + subCost
        let move = 0
        if (score[cell - 302] + 3 < best) {
          best = score[cell - 302] + 3
          move = 1
        }
        if (score[cell - 1] + 4 < best) {
          best = score[cell - 1] + 4
          move = 2
        }
        score[cell] = best
        step[cell] = move
        j = j + 1
      }
      i = i + 1
    }
    i = 320
    j = 301
    digest = mix(digest, score[i * 302 + j])
    while (i != 0 || j != 0) {
      let move = step[i * 302 + j]
      digest = mix(digest, move)
      if (move != 2) {
        i = i - 1
      }
      if (move != 1) {
        j = j - 1
      }
    }
    revision = revision + 1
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
