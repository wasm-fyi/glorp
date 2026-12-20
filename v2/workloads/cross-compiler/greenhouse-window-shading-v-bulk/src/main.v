module main

__global (
    zone_light []int
    lighting_minutes []int
    curtain []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Integrates moving exterior shadows across a greenhouse bay and resolves competing curtain levels.
@[export: 'benchmark']
fn benchmark() int {
    if zone_light.len == 0 {
        zone_light = []int{len: 96, init: 0}
    }
    if lighting_minutes.len == 0 {
        lighting_minutes = []int{len: 96, init: 0}
    }
    if curtain.len == 0 {
        curtain = []int{len: 96, init: 0}
    }
  mut digest := 17
  mut day := 0
  for day < 30 {
    mut room := 0
    for room < 96 {
      lighting_minutes[room] = 0
      curtain[room] = 0
      room = room + 1
    }
    mut hour := 0
    for hour < 112 {
      room = 0
      for room < 96 {
        mut shade := (room * 37 + 7 * (hour / 5) + day * 19) % 77
        mut solar := 48 + (hour * 31 + day * 11) % 137
        if shade < 28 {
          solar = solar * (23 + shade) / 63
        }
        mut desired := (room + 3 * day) % 37 + 101
        if solar > desired + 19 && curtain[room] < 4 {
          curtain[room] = curtain[room] + 1
        } else if solar < desired - 12 && curtain[room] > 0 {
          curtain[room] = curtain[room] - 1
        }
        zone_light[room] = solar * (8 - curtain[room]) / 8
        room = room + 1
      }
      room = 0
      for room < 96 {
        mut diffuse := (zone_light[room] * 6 + zone_light[(room + 95) % 96] + zone_light[(room + 1) % 96]) / 8
        if diffuse >= 96 {
          lighting_minutes[room] = lighting_minutes[room] + 5
        }
        room = room + 1
      }
      hour = hour + 1
    }
    room = 0
    for room < 96 {
      digest = mix(digest, lighting_minutes[room] * 3 + curtain[room])
      room = room + 1
    }
    day = day + 1
  }
  return digest
}
