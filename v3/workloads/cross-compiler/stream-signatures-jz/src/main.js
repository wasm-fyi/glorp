// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Aho-Corasick matching over symbol streams with inherited suffix matches.
const edge = new Int32Array(new ArrayBuffer(4 * 16384), 0, 16384)
const fail = new Int32Array(new ArrayBuffer(4 * 1024), 0, 1024)
const output = new Int32Array(new ArrayBuffer(4 * 1024), 0, 1024)
const queue = new Int32Array(new ArrayBuffer(4 * 1024), 0, 1024)
function symbol(word, offset, dictionary) {
  return ((Math.trunc(word/(offset + 1))) * 37 + (word % (offset + 3)) * 53 + offset * dictionary) % 16
}

function __workloadChecksum() {
  let digest = 17
  let dictionary = 0
  while (dictionary < 16) {
    let i = 0
    while (i < 16384) {
      edge[i] = 0
      i = i + 1
    }
    i = 0
    while (i < 1024) {
      fail[i] = 0
      output[i] = 0
      i = i + 1
    }
    let nodes = 1
    let word = 0
    while (word < 96) {
      let length = 2 + (word + dictionary) % 8
      let pos = 0
      let state = 0
      while (pos < length) {
        let key = state * 16 + symbol(word, pos, dictionary)
        if (edge[key] == 0) {
          edge[key] = nodes
          nodes = nodes + 1
        }
        state = edge[key]
        pos = pos + 1
      }
      output[state] = output[state] + word + 1
      word = word + 1
    }
    let read = 0
    let written = 0
    i = 0
    while (i < 16) {
      if (edge[i] != 0) {
        queue[written] = edge[i]
        written = written + 1
      }
      i = i + 1
    }
    while (read < written) {
      let node = queue[read]
      read = read + 1
      i = 0
      while (i < 16) {
        let slot = node * 16 + i
        let next = edge[slot]
        let fallback = edge[fail[node] * 16 + i]
        if (next == 0) {
          edge[slot] = fallback
        } else {
          fail[next] = fallback
          output[next] = output[next] + output[fallback]
          queue[written] = next
          written = written + 1
        }
        i = i + 1
      }
    }
    let state = 0
    i = 0
    while (i < 16384) {
      let slot = i % 29
      let word = (Math.trunc(i/29) * 37 + dictionary * 13) % 96
      let ch = (Math.trunc((i * 893 + (Math.trunc(i/7)) * 71)/13)) % 16
      if (slot < 2 + (word + dictionary) % 8) {
        ch = symbol(word, slot, dictionary)
      }
      state = edge[state * 16 + ch]
      digest = mix(digest, output[state])
      i = i + 1
    }
    dictionary = dictionary + 1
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
