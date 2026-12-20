module main

__global (
    luminance []int
    usable []int
    tile_exposure []int
    tile_saturation []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Accumulates optical exposure and saturation counts over masked tiles from a bank of inspection sensors.
@[export: 'benchmark']
fn benchmark() int {
    if luminance.len == 0 {
        luminance = []int{len: 20480, init: 0}
    }
    if usable.len == 0 {
        usable = []int{len: 20480, init: 0}
    }
    if tile_exposure.len == 0 {
        tile_exposure = []int{len: 80, init: 0}
    }
    if tile_saturation.len == 0 {
        tile_saturation = []int{len: 80, init: 0}
    }
  mut digest := 17
  mut frame := 0
  for frame < 18 {
    mut i := 0
    for i < 20480 {
      mut x := i % 160
      mut y := i / 160
      luminance[i] = (x * 31 + y * 19 + x * y * 13 + (x / 17) * frame * 47) % 1024
      mut mask_value := 1
      if (x * 11 + y * 17 + frame * 31) % 73 < 7 {
        mask_value = 0
      }
      usable[i] = mask_value
      i = i + 1
    }
    i = 0
    for i < 80 {
      tile_exposure[i] = 0
      tile_saturation[i] = 0
      i = i + 1
    }
    i = 0
    for i < 20480 {
      mut x := i % 160
      mut y := i / 160
      mut tile := (x / 16) + 10 * (y / 16)
      mut reading := luminance[i]
      tile_exposure[tile] = tile_exposure[tile] + reading * usable[i]
      if reading >= 984 && usable[i] > 0 {
        tile_saturation[tile] = tile_saturation[tile] + 1
      }
      i = i + 1
    }
    i = 0
    for i < 80 {
      digest = mix(digest, tile_exposure[i])
      digest = mix(digest, tile_saturation[i])
      i = i + 1
    }
    frame = frame + 1
  }
  return digest
}
