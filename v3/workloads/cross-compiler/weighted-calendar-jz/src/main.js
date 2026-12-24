// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Stable sort, binary-search predecessor index, DP and optimal job reconstruction.
const start = new Int32Array(new ArrayBuffer(4 * 384), 0, 384)
const finish = new Int32Array(new ArrayBuffer(4 * 384), 0, 384)
const reward = new Int32Array(new ArrayBuffer(4 * 384), 0, 384)
const prev = new Int32Array(new ArrayBuffer(4 * 384), 0, 384)
const optimum = new Int32Array(new ArrayBuffer(4 * 385), 0, 385)
const take = new Int32Array(new ArrayBuffer(4 * 384), 0, 384)

function __workloadChecksum() {
  let digest = 17
  let calendar = 0
  while (calendar < 60) {
    let i = 0
    while (i < 384) {
      let s = (i * 941 + (Math.trunc(i/17)) * 53 + calendar * 829) % 4096
      let e = s + (i * i + calendar * 23) % 127 + 1
      let w = (i * 127 + calendar * (i % 19)) % 281 + 1
      let j = i
      while (j > 0 && finish[j - 1] > e) {
        finish[j] = finish[j - 1]
        reward[j] = reward[j - 1]
        start[j] = start[j - 1]
        j = j - 1
      }
      finish[j] = e
      reward[j] = w
      start[j] = s
      i = i + 1
    }
    optimum[0] = 0
    i = 0
    while (i < 384) {
      let lo = 0
      let hi = i
      while (lo < hi) {
        let mid = Math.trunc((lo + hi)/2)
        if (finish[mid] <= start[i]) {
          lo = mid + 1
        } else {
          hi = mid
        }
      }
      prev[i] = lo
      let gain = reward[i] + optimum[lo]
      take[i] = 0
      optimum[i + 1] = optimum[i]
      if (gain > optimum[i]) {
        take[i] = 1
        optimum[i + 1] = gain
      }
      i = i + 1
    }
    i = 384
    digest = mix(digest, optimum[i])
    while (i > 0) {
      let j = i - 1
      if (take[j] != 0) {
        digest = mix(digest, start[j])
        digest = mix(digest, finish[j])
        i = prev[j]
      } else {
        i = j
      }
    }
    calendar = calendar + 1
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
