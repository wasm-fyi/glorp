package main

zone_light: [96]i32
lighting_minutes: [96]i32
curtain: [96]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Integrates moving exterior shadows across a greenhouse bay and resolves competing curtain levels.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  day: i32 = 0
  for (day < 30) {
    lighting_minutes = {}
    curtain = {}
    room: i32 = 0
    hour: i32 = 0
    for (hour < 112) {
      room = 0
      for (room < 96) {
        shade: i32 = (room * 37 + 7 * (hour / 5) + day * 19) % 77
        solar: i32 = 48 + (hour * 31 + day * 11) % 137
        if (shade < 28) {
          solar = solar * (23 + shade) / 63
        }
        desired: i32 = (room + 3 * day) % 37 + 101
        if (solar > desired + 19 && curtain[room] < 4) {
          curtain[room] = curtain[room] + 1
        } else if (solar < desired - 12 && curtain[room] > 0) {
          curtain[room] = curtain[room] - 1
        }
        zone_light[room] = solar * (8 - curtain[room]) / 8
        room = room + 1
      }
      room = 0
      for (room < 96) {
        diffuse: i32 = (zone_light[room] * 6 + zone_light[(room + 95) % 96] + zone_light[(room + 1) % 96]) / 8
        if (diffuse >= 96) {
          lighting_minutes[room] = lighting_minutes[room] + 5
        }
        room = room + 1
      }
      hour = hour + 1
    }
    room = 0
    for (room < 96) {
      digest = mix(digest, lighting_minutes[room] * 3 + curtain[room])
      room = room + 1
    }
    day = day + 1
  }
  return digest
}
