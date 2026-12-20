module main

__global (
    label []int
    size []int
    mins []int
    maxs []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Union-find labeling of islands in tiled categorical terrain with per-region bounds.
fn root(x int) int {
  mut node := x
  for label[node] != node {
    label[node] = label[label[node]]
    node = label[node]
  }
  return node
}
fn merge(first int, second int) int {
  mut a := root(first)
  mut b := root(second)
  if a != b {
    if size[b] > size[a] || (size[b] == size[a] && b < a) {
      mut temp := a
      a = b
      b = temp
    }
    label[b] = a
    size[a] = size[a] + size[b]
    if mins[b] < mins[a] {
      mins[a] = mins[b]
    }
    if maxs[b] > maxs[a] {
      maxs[a] = maxs[b]
    }
  }
  return 0
}
fn land(p int, season int) int {
  mut x := p % 120
  mut y := p / 120
  return (((x / 9) * (y / 7) * 5 + (x * 79 + y * 43 + season * 37) % 53) % 37) / 17
}
@[export: 'benchmark']
fn benchmark() int {
    if label.len == 0 {
        label = []int{len: 9600, init: 0}
    }
    if size.len == 0 {
        size = []int{len: 9600, init: 0}
    }
    if mins.len == 0 {
        mins = []int{len: 9600, init: 0}
    }
    if maxs.len == 0 {
        maxs = []int{len: 9600, init: 0}
    }
  mut digest := 17
  mut season := 0
  for season < 30 {
    mut p := 0
    for p < 9600 {
      label[p] = p
      size[p] = 1
      mins[p] = p
      maxs[p] = p
      p = p + 1
    }
    p = 0
    for p < 9600 {
      mut h := land(p, season)
      if h != 0 {
        if p % 120 != 0 && land(p - 1, season) == h {
          _ = merge(p, p - 1)
        }
        if p >= 120 && land(p - 120, season) == h {
          _ = merge(p, p - 120)
        }
      }
      p = p + 1
    }
    p = 0
    for p < 9600 {
      if land(p, season) != 0 {
        mut r := root(p)
        if p == mins[r] {
          digest = mix(digest, p)
          digest = mix(digest, size[r])
          digest = mix(digest, maxs[r])
        }
      }
      p = p + 1
    }
    season = season + 1
  }
  return digest
}
