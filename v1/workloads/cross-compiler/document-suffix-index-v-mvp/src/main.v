module main

__global (
    trans []int
    links []int
    lengths []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Builds a suffix automaton for symbolized document blocks and checks streaming substring membership.
@[export: 'benchmark']
fn benchmark() int {
    if trans.len == 0 {
        trans = []int{len: 24576, init: 0}
    }
    if links.len == 0 {
        links = []int{len: 3072, init: 0}
    }
    if lengths.len == 0 {
        lengths = []int{len: 3072, init: 0}
    }
  mut digest := 17
  mut document := 0
  for document < 26 {
    mut i := 0
    for i < 24576 {
      trans[i] = 0
      i = i + 1
    }
    links[1] = 0
    lengths[1] = 0
    mut used := 2
    mut last := 1
    mut pos := 0
    for pos < 1440 {
      mut symbol := (pos * 31 + (pos / 13) * 19 + document * (pos % 37)) % 8
      mut fresh := used
      used = used + 1
      lengths[fresh] = lengths[last] + 1
      mut cursor := last
      mut updating := 1
      for cursor > 0 && updating > 0 {
        mut edge := 8 * cursor + symbol
        if trans[edge] == 0 {
          trans[edge] = fresh
          cursor = links[cursor]
        } else {
          updating = 0
        }
      }
      if cursor == 0 {
        links[fresh] = 1
      } else {
        mut target := trans[8 * cursor + symbol]
        if lengths[cursor] + 1 == lengths[target] {
          links[fresh] = target
        } else {
          mut copy := used
          used = used + 1
          lengths[copy] = lengths[cursor] + 1
          links[copy] = links[target]
          i = 0
          for i < 8 {
            trans[8 * copy + i] = trans[8 * target + i]
            i = i + 1
          }
          updating = 1
          for cursor > 0 && updating > 0 {
            mut edge := 8 * cursor + symbol
            if trans[edge] == target {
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
    mut query_id := 0
    for query_id < 512 {
      mut origin := (query_id * 71 + document * 29) % 1384
      mut size := 3 + (query_id * 31 + document * 21) % 53
      mut state := 1
      mut matched := 0
      for matched < size && state > 0 {
        pos = origin + matched
        mut symbol := (pos * 31 + (pos / 13) * 19 + document * (pos % 37)) % 8
        if query_id % 3 == 0 && matched == size / 2 {
          symbol = (symbol + 3) % 8
        }
        state = trans[8 * state + symbol]
        if state > 0 {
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
