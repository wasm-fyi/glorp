package main

pool: [48]i32
previous_release: [48]i32
capacity: [48]i32
irrigation_shortfall: [48]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Simulates daily river-cascade dispatch under turbine ramp limits, spill events, and minimum downstream flow.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  basin: i32 = 0
  for (basin < 24) {
    station: i32 = 0
    for (station < 48) {
      capacity[station] = 11000 + (station * 1717 + basin * 1277) % 27001
      pool[station] = capacity[station] * 2 / 3
      previous_release[station] = 0
      irrigation_shortfall[station] = 0
      station = station + 1
    }
    day: i32 = 0
    for (day < 365) {
      upstream: i32 = 0
      storm_cycle: i32 = (day * 13 + day / 17 + basin * 31) % 97
      energy: i32 = 0
      overflow: i32 = 0
      station = 0
      for (station < 48) {
        inflow: i32 = (day * 151 + station * 83 + basin * 47) % 989
        if (storm_cycle > 78 && (station * 19 + day * 7) % 39 < 23) {
          inflow = inflow + 1017 + storm_cycle * 43
        }
        demand: i32 = 850 + (station * 59 + basin * 173 + day * 23) % 2400
        stored: i32 = pool[station] + upstream + inflow
        reserve: i32 = capacity[station] / 7
        target: i32 = (stored - reserve) / 6 + station % 11 * 73
        release: i32 = target
        ramp: i32 = 230 + (station * 17 + basin * 7) % 200
        if (release > previous_release[station] + ramp) {
          release = previous_release[station] + ramp
        }
        if (release < previous_release[station] - ramp) {
          release = previous_release[station] - ramp
        }
        if (release < 0) {
          release = 0
        }
        if (release > stored) {
          release = stored
        }
        if (release > 3460) {
          release = 3460
        }
        remaining: i32 = stored - release
        spill: i32 = 0
        if (remaining > capacity[station]) {
          spill = remaining - capacity[station]
          remaining = capacity[station]
        }
        supply: i32 = release + spill
        if (supply < demand) {
          irrigation_shortfall[station] = irrigation_shortfall[station] + demand - supply
        }
        allocation: i32 = demand
        if (allocation > supply / 3) {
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
    for (station < 48) {
      digest = mix(digest, pool[station])
      digest = mix(digest, irrigation_shortfall[station])
      station = station + 1
    }
    basin = basin + 1
  }
  return digest
}
