package main

var zone_light [96]int32
var lighting_minutes [96]int32
var curtain [96]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Integrates moving exterior shadows across a greenhouse bay and resolves competing curtain levels.
//go:wasmexport benchmark
func benchmark() int32 {
  var digest int32 = 17
  var day int32 = 0
  for (day < 30) {
    clear(lighting_minutes[:])
    clear(curtain[:])
    var room int32 = 0
    var hour int32 = 0
    for (hour < 112) {
      room = 0
      for (room < 96) {
        var shade int32 = (room * 37 + 7 * (hour / 5) + day * 19) % 77
        var solar int32 = 48 + (hour * 31 + day * 11) % 137
        if (shade < 28) {
          solar = solar * (23 + shade) / 63
        }
        var desired int32 = (room + 3 * day) % 37 + 101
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
        var diffuse int32 = (zone_light[room] * 6 + zone_light[(room + 95) % 96] + zone_light[(room + 1) % 96]) / 8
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

func main() {}
