package main

var x_values [768]int32
var y_values [768]int32
var bucket_head [1024]int32
var bucket_next [769]int32
var hull_stack [1536]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Constructs convex parcel boundaries using an integer monotone-chain hull over bucket-sorted survey points.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var parcel int32 = 0
  for (parcel < 26) {
    var x int32 = 0
    for (x < 1024) {
      bucket_head[x] = 0
      x = x + 1
    }
    var point int32 = 1
    for (point <= 768) {
      x = (point * 89 + parcel * 31) % 1024
      bucket_next[point] = bucket_head[x]
      bucket_head[x] = point
      point = point + 1
    }
    x = 0
    point = 0
    for (x < 1024) {
      var candidate int32 = bucket_head[x]
      if (candidate > 0) {
        x_values[point] = x
        y_values[point] = (candidate * 83 + (candidate / 17) * 59 + parcel * 23) % 1024
        point = point + 1
      }
      x = x + 1
    }
    var used int32 = 0
    var pass_id int32 = 0
    for (pass_id < 2) {
      var c int32 = 0
      var threshold int32 = used
      for (c < point) {
        var i int32 = c
        if (pass_id > 0) {
          i = point - c - 1
        }
        var dropping int32 = 1
        for (used >= threshold + 2 && dropping > 0) {
          var a int32 = hull_stack[used - 2]
          var b int32 = hull_stack[used - 1]
          var turn int32 = (x_values[b] - x_values[a]) * (y_values[i] - y_values[a]) - (y_values[b] - y_values[a]) * (x_values[i] - x_values[a])
          if (turn <= 0) {
            used = used - 1
          } else {
            dropping = 0
          }
        }
        hull_stack[used] = i
        used = used + 1
        c = c + 1
      }
      used = used - 1
      pass_id = pass_id + 1
    }
    var i int32 = 0
    var area2 int32 = 0
    for (i < used) {
      var current int32 = hull_stack[i]
      var successor int32 = hull_stack[(i + 1) % used]
      area2 = area2 + x_values[current] * y_values[successor] - y_values[current] * x_values[successor]
      i = i + 1
    }
    digest = mix(digest, used)
    digest = mix(digest, area2)
    parcel = parcel + 1
  }
  return digest
}

func main() {}
