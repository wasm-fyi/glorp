package main

var coverage_mask [4096]int32
var pending_mask [4096]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Removes speckle and bridges small gaps in binary coverage masks with alternating cross stencils.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var frame int32 = 0
  for (frame < 25) {
    var pixel int32 = 0
    for (pixel < 4096) {
      var x int32 = pixel % 64
      var y int32 = pixel / 64
      var footprint int32 = ((x / 9) * (y / 7) + frame * (y / 11) + x * 3 + y * 5) % 47
      var assigned int32 = 0
      if (footprint < 18 || ((x + y + frame) % 16 < 10 && (x + 3 * y + frame) % 37 < 25)) {
        assigned = 1
      }
      if ((x * 13 + y * 19 + frame * 17) % 61 < 4) {
        assigned = 1 - assigned
      }
      coverage_mask[pixel] = assigned
      pixel = pixel + 1
    }
    var phase int32 = 0
    for (phase < 4) {
      pixel = 0
      for (pixel < 4096) {
        var count int32 = coverage_mask[pixel]
        if (pixel % 64 > 0) {
          count = count + coverage_mask[pixel - 1]
        }
        if (pixel % 64 < 63) {
          count = count + coverage_mask[pixel + 1]
        }
        if (pixel >= 64) {
          count = count + coverage_mask[pixel - 64]
        }
        if (pixel < 4032) {
          count = count + coverage_mask[pixel + 64]
        }
        var assigned int32 = 0
        if (phase == 0 || phase == 3) {
          if (count == 5) {
            assigned = 1
          }
        } else {
          if (count > 0) {
            assigned = 1
          }
        }
        pending_mask[pixel] = assigned
        pixel = pixel + 1
      }
      pixel = 0
      for (pixel < 4096) {
        coverage_mask[pixel] = pending_mask[pixel]
        pixel = pixel + 1
      }
      phase = phase + 1
    }
    var y int32 = 0
    for (y < 64) {
      var x int32 = 0
      var runs int32 = 0
      var prev int32 = 0
      var pixels int32 = 0
      for (x < 64) {
        var value int32 = coverage_mask[y * 64 + x]
        if (value > prev) {
          runs = runs + 1
        }
        pixels = pixels + value
        prev = value
        x = x + 1
      }
      digest = mix(digest, 65 * runs + pixels)
      y = y + 1
    }
    frame = frame + 1
  }
  return digest
}

func main() {}
