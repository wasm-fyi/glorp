package main

trans: [24576]i32
links: [3072]i32
lengths: [3072]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Builds a suffix automaton for symbolized document blocks and checks streaming substring membership.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  document: i32 = 0
  for (document < 26) {
    i: i32 = 0
    for (i < 24576) {
      trans[i] = 0
      i = i + 1
    }
    links[1] = 0
    lengths[1] = 0
    used: i32 = 2
    last: i32 = 1
    pos: i32 = 0
    for (pos < 1440) {
      symbol: i32 = (pos * 31 + (pos / 13) * 19 + document * (pos % 37)) % 8
      fresh: i32 = used
      used = used + 1
      lengths[fresh] = lengths[last] + 1
      cursor: i32 = last
      updating: i32 = 1
      for (cursor > 0 && updating > 0) {
        edge: i32 = 8 * cursor + symbol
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
        target: i32 = trans[8 * cursor + symbol]
        if (lengths[cursor] + 1 == lengths[target]) {
          links[fresh] = target
        } else {
          copy: i32 = used
          used = used + 1
          lengths[copy] = lengths[cursor] + 1
          links[copy] = links[target]
          i = 0
          for (i < 8) {
            trans[8 * copy + i] = trans[8 * target + i]
            i = i + 1
          }
          updating = 1
          for (cursor > 0 && updating > 0) {
            edge: i32 = 8 * cursor + symbol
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
    query_id: i32 = 0
    for (query_id < 512) {
      origin: i32 = (query_id * 71 + document * 29) % 1384
      size: i32 = 3 + (query_id * 31 + document * 21) % 53
      state: i32 = 1
      matched: i32 = 0
      for (matched < size && state > 0) {
        pos = origin + matched
        symbol: i32 = (pos * 31 + (pos / 13) * 19 + document * (pos % 37)) % 8
        if (query_id % 3 == 0 && matched == size / 2) {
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
