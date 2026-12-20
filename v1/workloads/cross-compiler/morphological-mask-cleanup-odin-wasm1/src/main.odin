package main

coverage_mask: [4096]i32
pending_mask: [4096]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Removes speckle and bridges small gaps in binary coverage masks with alternating cross stencils.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  frame: i32 = 0
  for (frame < 25) {
    pixel: i32 = 0
    for (pixel < 4096) {
      x: i32 = pixel % 64
      y: i32 = pixel / 64
      footprint: i32 = ((x / 9) * (y / 7) + frame * (y / 11) + x * 3 + y * 5) % 47
      assigned: i32 = 0
      if (footprint < 18 || ((x + y + frame) % 16 < 10 && (x + 3 * y + frame) % 37 < 25)) {
        assigned = 1
      }
      if ((x * 13 + y * 19 + frame * 17) % 61 < 4) {
        assigned = 1 - assigned
      }
      coverage_mask[pixel] = assigned
      pixel = pixel + 1
    }
    phase: i32 = 0
    for (phase < 4) {
      pixel = 0
      for (pixel < 4096) {
        count: i32 = coverage_mask[pixel]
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
        assigned: i32 = 0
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
    y: i32 = 0
    for (y < 64) {
      x: i32 = 0
      runs: i32 = 0
      prev: i32 = 0
      pixels: i32 = 0
      for (x < 64) {
        value: i32 = coverage_mask[y * 64 + x]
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
