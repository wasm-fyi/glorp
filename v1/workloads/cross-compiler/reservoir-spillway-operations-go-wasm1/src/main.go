package main

var pool [48]int32
var previous_release [48]int32
var capacity [48]int32
var irrigation_shortfall [48]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Simulates daily river-cascade dispatch under turbine ramp limits, spill events, and minimum downstream flow.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var basin int32 = 0
  for (basin < 24) {
    var station int32 = 0
    for (station < 48) {
      capacity[station] = 11000 + (station * 1717 + basin * 1277) % 27001
      pool[station] = capacity[station] * 2 / 3
      previous_release[station] = 0
      irrigation_shortfall[station] = 0
      station = station + 1
    }
    var day int32 = 0
    for (day < 365) {
      var upstream int32 = 0
      var storm_cycle int32 = (day * 13 + day / 17 + basin * 31) % 97
      var energy int32 = 0
      var overflow int32 = 0
      station = 0
      for (station < 48) {
        var inflow int32 = (day * 151 + station * 83 + basin * 47) % 989
        if (storm_cycle > 78 && (station * 19 + day * 7) % 39 < 23) {
          inflow = inflow + 1017 + storm_cycle * 43
        }
        var demand int32 = 850 + (station * 59 + basin * 173 + day * 23) % 2400
        var stored int32 = pool[station] + upstream + inflow
        var reserve int32 = capacity[station] / 7
        var target int32 = (stored - reserve) / 6 + station % 11 * 73
        var release int32 = target
        var ramp int32 = 230 + (station * 17 + basin * 7) % 200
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
        var remaining int32 = stored - release
        var spill int32 = 0
        if (remaining > capacity[station]) {
          spill = remaining - capacity[station]
          remaining = capacity[station]
        }
        var supply int32 = release + spill
        if (supply < demand) {
          irrigation_shortfall[station] = irrigation_shortfall[station] + demand - supply
        }
        var allocation int32 = demand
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

func main() {}
