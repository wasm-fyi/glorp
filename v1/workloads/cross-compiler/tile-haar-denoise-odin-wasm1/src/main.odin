package main

image: [4096]i32
lifting: [64]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Performs three levels of reversible integer Haar lifting and hard-threshold denoising on tiled scanner images.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  tile: i32 = 0
  for (tile < 28) {
    pos: i32 = 0
    for (pos < 4096) {
      y: i32 = pos / 64
      x: i32 = pos % 64
      image[pos] = (x * 13 + y * 17 + (x / 9) * (y / 13) * 71 + tile * 19) % 257 + (x * y * 31 + tile) % 23
      pos = pos + 1
    }
    span: i32 = 64
    for (span > 8) {
      axis: i32 = 0
      for (axis < 2) {
        scan: i32 = 0
        for (scan < span) {
          starting: i32 = scan * 64
          stride: i32 = 1
          if (axis == 1) {
            starting = scan
            stride = 64
          }
          pair: i32 = 0
          half: i32 = span / 2
          for (pair < half) {
            p: i32 = starting + pair * 2 * stride
            a: i32 = image[p]
            d: i32 = image[p + stride] - a
            lifting[pair] = a + d / 2
            lifting[pair + half] = d
            pair = pair + 1
          }
          pixel: i32 = 0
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
        detail: i32 = image[pos]
        if (detail > -13 && detail < 13) {
          image[pos] = 0
        }
      }
      pos = pos + 1
    }
    span = 16
    for (span <= 64) {
      axis: i32 = 0
      for (axis < 2) {
        scan: i32 = 0
        for (scan < span) {
          starting: i32 = scan
          stride: i32 = 64
          if (axis == 1) {
            starting = scan * 64
            stride = 1
          }
          pair: i32 = 0
          half: i32 = span / 2
          for (pair < half) {
            avg: i32 = image[starting + pair * stride]
            d: i32 = image[starting + (pair + half) * stride]
            a: i32 = avg - d / 2
            lifting[2 * pair] = a
            lifting[2 * pair + 1] = a + d
            pair = pair + 1
          }
          pixel: i32 = 0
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
