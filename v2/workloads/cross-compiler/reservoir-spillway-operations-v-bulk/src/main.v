module main

__global (
    pool []int
    previous_release []int
    capacity []int
    irrigation_shortfall []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Simulates daily river-cascade dispatch under turbine ramp limits, spill events, and minimum downstream flow.
@[export: 'benchmark']
fn benchmark() int {
    if pool.len == 0 {
        pool = []int{len: 48, init: 0}
    }
    if previous_release.len == 0 {
        previous_release = []int{len: 48, init: 0}
    }
    if capacity.len == 0 {
        capacity = []int{len: 48, init: 0}
    }
    if irrigation_shortfall.len == 0 {
        irrigation_shortfall = []int{len: 48, init: 0}
    }
  mut digest := 17
  mut basin := 0
  for basin < 24 {
    mut station := 0
    for station < 48 {
      capacity[station] = 11000 + (station * 1717 + basin * 1277) % 27001
      pool[station] = capacity[station] * 2 / 3
      previous_release[station] = 0
      irrigation_shortfall[station] = 0
      station = station + 1
    }
    mut day := 0
    for day < 365 {
      mut upstream := 0
      mut storm_cycle := (day * 13 + day / 17 + basin * 31) % 97
      mut energy := 0
      mut overflow := 0
      station = 0
      for station < 48 {
        mut inflow := (day * 151 + station * 83 + basin * 47) % 989
        if storm_cycle > 78 && (station * 19 + day * 7) % 39 < 23 {
          inflow = inflow + 1017 + storm_cycle * 43
        }
        mut demand := 850 + (station * 59 + basin * 173 + day * 23) % 2400
        mut stored := pool[station] + upstream + inflow
        mut reserve := capacity[station] / 7
        mut target := (stored - reserve) / 6 + station % 11 * 73
        mut release := target
        mut ramp := 230 + (station * 17 + basin * 7) % 200
        if release > previous_release[station] + ramp {
          release = previous_release[station] + ramp
        }
        if release < previous_release[station] - ramp {
          release = previous_release[station] - ramp
        }
        if release < 0 {
          release = 0
        }
        if release > stored {
          release = stored
        }
        if release > 3460 {
          release = 3460
        }
        mut remaining := stored - release
        mut spill := 0
        if remaining > capacity[station] {
          spill = remaining - capacity[station]
          remaining = capacity[station]
        }
        mut supply := release + spill
        if supply < demand {
          irrigation_shortfall[station] = irrigation_shortfall[station] + demand - supply
        }
        mut allocation := demand
        if allocation > supply / 3 {
          allocation = supply / 3
        }
        upstream = supply - allocation
        energy = energy + release * (12 + remaining / 1024)
        overflow = overflow + spill
        pool[station] = remaining
        previous_release[station] = release
        station = station + 1
      }
      digest = mix(digest, energy)
      digest = mix(digest, overflow)
      day = day + 1
    }
    station = 0
    for station < 48 {
      digest = mix(digest, pool[station])
      digest = mix(digest, irrigation_shortfall[station])
      station = station + 1
    }
    basin = basin + 1
  }
  return digest
}
