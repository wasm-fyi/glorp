module main

__global (
    coverage_mask []int
    pending_mask []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Removes speckle and bridges small gaps in binary coverage masks with alternating cross stencils.
@[export: 'benchmark']
fn benchmark() int {
    if coverage_mask.len == 0 {
        coverage_mask = []int{len: 4096, init: 0}
    }
    if pending_mask.len == 0 {
        pending_mask = []int{len: 4096, init: 0}
    }
  mut digest := 17
  mut frame := 0
  for frame < 25 {
    mut pixel := 0
    for pixel < 4096 {
      mut x := pixel % 64
      mut y := pixel / 64
      mut footprint := ((x / 9) * (y / 7) + frame * (y / 11) + x * 3 + y * 5) % 47
      mut assigned := 0
      if footprint < 18 || ((x + y + frame) % 16 < 10 && (x + 3 * y + frame) % 37 < 25) {
        assigned = 1
      }
      if (x * 13 + y * 19 + frame * 17) % 61 < 4 {
        assigned = 1 - assigned
      }
      coverage_mask[pixel] = assigned
      pixel = pixel + 1
    }
    mut phase := 0
    for phase < 4 {
      pixel = 0
      for pixel < 4096 {
        mut count := coverage_mask[pixel]
        if pixel % 64 > 0 {
          count = count + coverage_mask[pixel - 1]
        }
        if pixel % 64 < 63 {
          count = count + coverage_mask[pixel + 1]
        }
        if pixel >= 64 {
          count = count + coverage_mask[pixel - 64]
        }
        if pixel < 4032 {
          count = count + coverage_mask[pixel + 64]
        }
        mut assigned := 0
        if phase == 0 || phase == 3 {
          if count == 5 {
            assigned = 1
          }
        } else {
          if count > 0 {
            assigned = 1
          }
        }
        pending_mask[pixel] = assigned
        pixel = pixel + 1
      }
      pixel = 0
      for pixel < 4096 {
        coverage_mask[pixel] = pending_mask[pixel]
        pixel = pixel + 1
      }
      phase = phase + 1
    }
    mut y := 0
    for y < 64 {
      mut x := 0
      mut runs := 0
      mut prev := 0
      mut pixels := 0
      for x < 64 {
        mut value := coverage_mask[y * 64 + x]
        if value > prev {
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
