package main

var image [4096]int32
var lifting [64]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Performs three levels of reversible integer Haar lifting and hard-threshold denoising on tiled scanner images.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var tile int32 = 0
  for (tile < 28) {
    var pos int32 = 0
    for (pos < 4096) {
      var y int32 = pos / 64
      var x int32 = pos % 64
      image[pos] = (x * 13 + y * 17 + (x / 9) * (y / 13) * 71 + tile * 19) % 257 + (x * y * 31 + tile) % 23
      pos = pos + 1
    }
    var span int32 = 64
    for (span > 8) {
      var axis int32 = 0
      for (axis < 2) {
        var scan int32 = 0
        for (scan < span) {
          var starting int32 = scan * 64
          var stride int32 = 1
          if (axis == 1) {
            starting = scan
            stride = 64
          }
          var pair int32 = 0
          var half int32 = span / 2
          for (pair < half) {
            var p int32 = starting + pair * 2 * stride
            var a int32 = image[p]
            var d int32 = image[p + stride] - a
            lifting[pair] = a + d / 2
            lifting[pair + half] = d
            pair = pair + 1
          }
          var pixel int32 = 0
          for (pixel < span) {
            image[starting + pixel * stride] = lifting[pixel]
            pixel = pixel + 1
          }
          scan = scan + 1
        }
        axis = axis + 1
      }
      span = span / 2
    }
    pos = 0
    for (pos < 4096) {
      if (pos / 64 >= 8 || pos % 64 >= 8) {
        var detail int32 = image[pos]
        if (detail > -13 && detail < 13) {
          image[pos] = 0
        }
      }
      pos = pos + 1
    }
    span = 16
    for (span <= 64) {
      var axis int32 = 0
      for (axis < 2) {
        var scan int32 = 0
        for (scan < span) {
          var starting int32 = scan
          var stride int32 = 64
          if (axis == 1) {
            starting = scan * 64
            stride = 1
          }
          var pair int32 = 0
          var half int32 = span / 2
          for (pair < half) {
            var avg int32 = image[starting + pair * stride]
            var d int32 = image[starting + (pair + half) * stride]
            var a int32 = avg - d / 2
            lifting[2 * pair] = a
            lifting[2 * pair + 1] = a + d
            pair = pair + 1
          }
          var pixel int32 = 0
          for (pixel < span) {
            image[starting + pixel * stride] = lifting[pixel]
            pixel = pixel + 1
          }
          scan = scan + 1
        }
        axis = axis + 1
      }
      span = span * 2
    }
    pos = 0
    for (pos < 4096) {
      digest = mix(digest, image[pos] + 1024)
      pos = pos + 1
    }
    tile = tile + 1
  }
  return digest
}

func main() {}
