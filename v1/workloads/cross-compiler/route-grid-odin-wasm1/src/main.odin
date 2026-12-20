package main

dist: [768]i32
todo: [768]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Dijkstra routing over a directed cost grid with intermittent blocked roads.
relax :: proc "contextless" (here: i32, there: i32, weight: i32) -> i32 {
  if (todo[there] == 0 && dist[here] + weight < dist[there]) {
    dist[there] = dist[here] + weight
  }
  return 0
}
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  source: i32 = 0
  for (source < 8) {
    i: i32 = 0
    for (i < 768) {
      dist[i] = 100000
      todo[i] = 0
      i = i + 1
    }
    dist[source * 91] = 0
    work: i32 = 0
    for (work < 768) {
      here: i32 = -1
      best: i32 = 100000
      i = 0
      for (i < 768) {
        if (todo[i] == 0 && dist[i] < best) {
          here = i
          best = dist[i]
        }
        i = i + 1
      }
      if (here < 0) {
        break
      }
      todo[here] = 1
      cost: i32 = (here * 97 + source * 11) % 31
      if (here % 32 != 0 && cost != 5) {
        _ = relax(here, here - 1, cost + 1)
      }
      if (here % 32 != 31 && cost != 7) {
        _ = relax(here, here + 1, cost + 3)
      }
      if (here >= 32 && cost != 11) {
        _ = relax(here, here - 32, (cost * 3) % 19 + 2)
      }
      if (here < 736 && cost != 13) {
        _ = relax(here, here + 32, (cost * 7) % 23 + 1)
      }
      work = work + 1
    }
    i = 0
    for (i < 768) {
      digest = mix(digest, dist[i])
      i = i + 1
    }
    source = source + 1
  }
  return digest
}
