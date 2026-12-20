package main

var label [9600]int32
var size [9600]int32
var mins [9600]int32
var maxs [9600]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Union-find labeling of islands in tiled categorical terrain with per-region bounds.
func root(x int32) int32 {
  var node int32 = x
  for (label[node] != node) {
    label[node] = label[label[node]]
    node = label[node]
  }
  return node
}
func merge(first int32, second int32) int32 {
  var a int32 = root(first)
  var b int32 = root(second)
  if (a != b) {
    if (size[b] > size[a] || (size[b] == size[a] && b < a)) {
      var temp int32 = a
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
func land(p int32, season int32) int32 {
  var x int32 = p % 120
  var y int32 = p / 120
  return (((x / 9) * (y / 7) * 5 + (x * 79 + y * 43 + season * 37) % 53) % 37) / 17
}
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var season int32 = 0
  for (season < 30) {
    var p int32 = 0
    for (p < 9600) {
      label[p] = p
      size[p] = 1
      mins[p] = p
      maxs[p] = p
      p = p + 1
    }
    p = 0
    for (p < 9600) {
      var h int32 = land(p, season)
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
        var r int32 = root(p)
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

func main() {}
