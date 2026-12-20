// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Simulates daily river-cascade dispatch under turbine ramp limits, spill events, and minimum downstream flow.
///|
pub fn benchmark() -> Int {
  let pool : FixedArray[Int] = FixedArray::make(48, 0)
  let previous_release : FixedArray[Int] = FixedArray::make(48, 0)
  let capacity : FixedArray[Int] = FixedArray::make(48, 0)
  let irrigation_shortfall : FixedArray[Int] = FixedArray::make(48, 0)
  let mut digest = 17
  let mut basin = 0
  while (basin < 24) {
    let mut station = 0
    while (station < 48) {
      capacity[station] = 11000 + (station * 1717 + basin * 1277) % 27001
      pool[station] = capacity[station] * 2 / 3
      previous_release[station] = 0
      irrigation_shortfall[station] = 0
      station = station + 1
    }
    let mut day = 0
    while (day < 365) {
      let mut upstream = 0
      let storm_cycle = (day * 13 + day / 17 + basin * 31) % 97
      let mut energy = 0
      let mut overflow = 0
      station = 0
      while (station < 48) {
        let mut inflow = (day * 151 + station * 83 + basin * 47) % 989
        if (storm_cycle > 78 && (station * 19 + day * 7) % 39 < 23) {
          inflow = inflow + 1017 + storm_cycle * 43
        }
        let demand = 850 + (station * 59 + basin * 173 + day * 23) % 2400
        let stored = pool[station] + upstream + inflow
        let reserve = capacity[station] / 7
        let target = (stored - reserve) / 6 + station % 11 * 73
        let mut release = target
        let ramp = 230 + (station * 17 + basin * 7) % 200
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
        let mut remaining = stored - release
        let mut spill = 0
        if (remaining > capacity[station]) {
          spill = remaining - capacity[station]
          remaining = capacity[station]
        }
        let supply = release + spill
        if (supply < demand) {
          irrigation_shortfall[station] = irrigation_shortfall[station] + demand - supply
        }
        let mut allocation = demand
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
    while (station < 48) {
      digest = mix(digest, pool[station])
      digest = mix(digest, irrigation_shortfall[station])
      station = station + 1
    }
    basin = basin + 1
  }
  return digest
}
