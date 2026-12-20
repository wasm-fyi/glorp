module main

__global (
    moisture []int
    duty []int
    flow []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Integrates water usage and threshold driven valve duty in a multi-zone orchard across varying soil retention.
@[export: 'benchmark']
fn benchmark() int {
    if moisture.len == 0 {
        moisture = []int{len: 128, init: 0}
    }
    if duty.len == 0 {
        duty = []int{len: 128, init: 0}
    }
    if flow.len == 0 {
        flow = []int{len: 128, init: 0}
    }
  mut digest := 17
  mut weather := 0
  for weather < 36 {
    mut sector := 0
    for sector < 128 {
      duty[sector] = 0
      flow[sector] = 0
      sector = sector + 1
    }
    sector = 0
    for sector < 128 {
      moisture[sector] = (19 * sector + 23 * weather) % 213 + 310
      sector = sector + 1
    }
    mut tick := 0
    for tick < 218 {
      sector = 0
      for sector < 128 {
        mut dry := (17 * sector + 11 * tick + weather * 5) % 14 + 2
        mut rain_amount := (7 * tick + weather * 19) % 89
        if rain_amount < 9 {
          dry = dry - 17
        }
        if moisture[sector] < 290 && duty[sector] < 5 {
          duty[sector] = duty[sector] + 1
        } else if moisture[sector] > 431 && duty[sector] > 0 {
          duty[sector] = duty[sector] - 1
        }
        mut delivered := duty[sector] * (3 + sector % 4)
        flow[sector] = flow[sector] + delivered
        moisture[sector] = moisture[sector] - dry + delivered
        sector = sector + 1
      }
      tick = tick + 1
    }
    sector = 0
    for sector < 128 {
      digest = mix(digest, moisture[sector] + flow[sector] * 3 + duty[sector])
      sector = sector + 1
    }
    weather = weather + 1
  }
  return digest
}
