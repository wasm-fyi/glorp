package main

label: [9600]i32
size: [9600]i32
mins: [9600]i32
maxs: [9600]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Union-find labeling of islands in tiled categorical terrain with per-region bounds.
root :: proc "contextless" (x: i32) -> i32 {
  node: i32 = x
  for (label[node] != node) {
    label[node] = label[label[node]]
    node = label[node]
  }
  return node
}
merge :: proc "contextless" (first: i32, second: i32) -> i32 {
  a: i32 = root(first)
  b: i32 = root(second)
  if (a != b) {
    if (size[b] > size[a] || (size[b] == size[a] && b < a)) {
      temp: i32 = a
      a = b
      b = temp
    }
    label[b] = a
    size[a] = size[a] + size[b]
    if (mins[b] < mins[a]) {
      mins[a] = mins[b]
    }
    if (maxs[b] > maxs[a]) {
      maxs[a] = maxs[b]
    }
  }
  return 0
}
land :: proc "contextless" (p: i32, season: i32) -> i32 {
  x: i32 = p % 120
  y: i32 = p / 120
  return (((x / 9) * (y / 7) * 5 + (x * 79 + y * 43 + season * 37) % 53) % 37) / 17
}
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  season: i32 = 0
  for (season < 30) {
    p: i32 = 0
    for (p < 9600) {
      label[p] = p
      size[p] = 1
      mins[p] = p
      maxs[p] = p
      p = p + 1
    }
    p = 0
    for (p < 9600) {
      h: i32 = land(p, season)
      if (h != 0) {
        if (p % 120 != 0 && land(p - 1, season) == h) {
          _ = merge(p, p - 1)
        }
        if (p >= 120 && land(p - 120, season) == h) {
          _ = merge(p, p - 120)
        }
      }
      p = p + 1
    }
    p = 0
    for (p < 9600) {
      if (land(p, season) != 0) {
        r: i32 = root(p)
        if (p == mins[r]) {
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
