package main

pixels: [12288]i32
gradient: [12288]i32
orientation: [12288]i32
histogram: [192]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Sobel gradients, non-maximum suppression and orientation histograms.
absolute :: proc "contextless" (x: i32) -> i32 {
  if (x < 0) {
    return -x
  }
  return x
}
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  frame: i32 = 0
  for (frame < 14) {
    i: i32 = 0
    for (i < 12288) {
      x: i32 = i % 128
      y: i32 = i / 128
      pixels[i] = (x * x + y * 9 + frame * 21 + (x / 23) * (y / 14) * 71) % 256
      gradient[i] = 0
      i = i + 1
    }
    i = 0
    for (i < 192) {
      histogram[i] = 0
      i = i + 1
    }
    y: i32 = 1
    for (y < 95) {
      x: i32 = 1
      for (x < 127) {
        p: i32 = y * 128 + x
        a: i32 = pixels[p - 129]
        b: i32 = pixels[p - 128]
        c: i32 = pixels[p - 127]
        d: i32 = pixels[p - 1]
        f: i32 = pixels[p + 1]
        g: i32 = pixels[p + 127]
        h: i32 = pixels[p + 128]
        j: i32 = pixels[p + 129]
        gx: i32 = c + 2 * f + j - a - 2 * d - g
        gy: i32 = g + 2 * h + j - a - 2 * b - c
        ax: i32 = absolute(gx)
        ay: i32 = absolute(gy)
        dir: i32 = 0
        if (ay * 2 < ax) {
          dir = 0
        } else if (ax * 2 < ay) {
          dir = 1
        } else if (gx * gy >= 0) {
          dir = 2
        } else {
          dir = 3
        }
        orientation[p] = dir
        gradient[p] = ax + ay
        x = x + 1
      }
      y = y + 1
    }
    y = 1
    for (y < 95) {
      x: i32 = 1
      for (x < 127) {
        p: i32 = y * 128 + x
        dir: i32 = orientation[p]
        offset: i32 = 1
        if (dir == 1) {
          offset = 128
        } else if (dir == 2) {
          offset = 129
        } else if (dir == 3) {
          offset = 127
        }
        weight: i32 = gradient[p]
        if (weight > gradient[p - offset] && weight >= gradient[p + offset]) {
          bin: i32 = ((y / 16) * 8 + x / 16) * 4 + dir
          histogram[bin] = histogram[bin] + weight
        }
        x = x + 1
      }
      y = y + 1
    }
    i = 0
    for (i < 192) {
      digest = mix(digest, histogram[i])
      i = i + 1
    }
    frame = frame + 1
  }
  return digest
}
