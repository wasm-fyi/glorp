package main

luminance: [20480]i32
usable: [20480]i32
tile_exposure: [80]i32
tile_saturation: [80]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Accumulates optical exposure and saturation counts over masked tiles from a bank of inspection sensors.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  frame: i32 = 0
  for (frame < 18) {
    i: i32 = 0
    for (i < 20480) {
      x: i32 = i % 160
      y: i32 = i / 160
      luminance[i] = (x * 31 + y * 19 + x * y * 13 + (x / 17) * frame * 47) % 1024
      mask_value: i32 = 1
      if ((x * 11 + y * 17 + frame * 31) % 73 < 7) {
        mask_value = 0
      }
      usable[i] = mask_value
      i = i + 1
    }
    i = 0
    for (i < 80) {
      tile_exposure[i] = 0
      tile_saturation[i] = 0
      i = i + 1
    }
    i = 0
    for (i < 20480) {
      x: i32 = i % 160
      y: i32 = i / 160
      tile: i32 = (x / 16) + 10 * (y / 16)
      reading: i32 = luminance[i]
      tile_exposure[tile] = tile_exposure[tile] + reading * usable[i]
      if (reading >= 984 && usable[i] > 0) {
        tile_saturation[tile] = tile_saturation[tile] + 1
      }
      i = i + 1
    }
    i = 0
    for (i < 80) {
      digest = mix(digest, tile_exposure[i])
      digest = mix(digest, tile_saturation[i])
      i = i + 1
    }
    frame = frame + 1
  }
  return digest
}
