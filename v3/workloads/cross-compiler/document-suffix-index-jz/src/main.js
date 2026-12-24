function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Builds a suffix automaton for symbolized document blocks and checks streaming substring membership.
const trans = new Int32Array(new ArrayBuffer(4 * 24576), 0, 24576)
const links = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)
const lengths = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)

function __workloadChecksum() {
  let digest = 17
  let document = 0
  while (document < 26) {
    let i = 0
    while (i < 24576) {
      trans[i] = 0
      i = i + 1
    }
    links[1] = 0
    lengths[1] = 0
    let used = 2
    let last = 1
    let pos = 0
    while (pos < 1440) {
      let symbol = (pos * 31 + quot(pos, 13) * 19 + document * (pos % 37)) % 8
      let fresh = used
      used = used + 1
      lengths[fresh] = lengths[last] + 1
      let cursor = last
      let updating = 1
      while (cursor > 0 && updating > 0) {
        let edge = 8 * cursor + symbol
        if (trans[edge] == 0) {
          trans[edge] = fresh
          cursor = links[cursor]
        } else {
          updating = 0
        }
      }
      if (cursor == 0) {
        links[fresh] = 1
      } else {
        let target = trans[8 * cursor + symbol]
        if (lengths[cursor] + 1 == lengths[target]) {
          links[fresh] = target
        } else {
          let copy = used
          used = used + 1
          lengths[copy] = lengths[cursor] + 1
          links[copy] = links[target]
          i = 0
          while (i < 8) {
            trans[8 * copy + i] = trans[8 * target + i]
            i = i + 1
          }
          updating = 1
          while (cursor > 0 && updating > 0) {
            let edge = 8 * cursor + symbol
            if (trans[edge] == target) {
              trans[edge] = copy
              cursor = links[cursor]
            } else {
              updating = 0
            }
          }
          links[target] = copy
          links[fresh] = copy
        }
      }
      last = fresh
      pos = pos + 1
    }
    let query_id = 0
    while (query_id < 512) {
      let origin = (query_id * 71 + document * 29) % 1384
      let size = 3 + (query_id * 31 + document * 21) % 53
      let state = 1
      let matched = 0
      while (matched < size && state > 0) {
        pos = origin + matched
        let symbol = (pos * 31 + quot(pos, 13) * 19 + document * (pos % 37)) % 8
        if (query_id % 3 == 0 && matched == quot(size, 2)) {
          symbol = (symbol + 3) % 8
        }
        state = trans[8 * state + symbol]
        if (state > 0) {
          matched = matched + 1
        }
      }
      digest = mix(digest, matched)
      query_id = query_id + 1
    }
    document = document + 1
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
