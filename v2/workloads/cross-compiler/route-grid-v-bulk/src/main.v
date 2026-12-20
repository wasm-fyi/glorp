module main

__global (
    dist []int
    todo []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Dijkstra routing over a directed cost grid with intermittent blocked roads.
fn relax(here int, there int, weight int) int {
  if todo[there] == 0 && dist[here] + weight < dist[there] {
    dist[there] = dist[here] + weight
  }
  return 0
}
@[export: 'benchmark']
fn benchmark() int {
    if dist.len == 0 {
        dist = []int{len: 768, init: 0}
    }
    if todo.len == 0 {
        todo = []int{len: 768, init: 0}
    }
  mut digest := 17
  mut source := 0
  for source < 8 {
    mut i := 0
    for i < 768 {
      dist[i] = 100000
      todo[i] = 0
      i = i + 1
    }
    dist[source * 91] = 0
    mut work := 0
    for work < 768 {
      mut here := -1
      mut best := 100000
      i = 0
      for i < 768 {
        if todo[i] == 0 && dist[i] < best {
          here = i
          best = dist[i]
        }
        i = i + 1
      }
      if here < 0 {
        break
      }
      todo[here] = 1
      mut cost := (here * 97 + source * 11) % 31
      if here % 32 != 0 && cost != 5 {
        _ = relax(here, here - 1, cost + 1)
      }
      if here % 32 != 31 && cost != 7 {
        _ = relax(here, here + 1, cost + 3)
      }
      if here >= 32 && cost != 11 {
        _ = relax(here, here - 32, (cost * 3) % 19 + 2)
      }
      if here < 736 && cost != 13 {
        _ = relax(here, here + 32, (cost * 7) % 23 + 1)
      }
      work = work + 1
    }
    i = 0
    for i < 768 {
      digest = mix(digest, dist[i])
      i = i + 1
    }
    source = source + 1
  }
  return digest
}
