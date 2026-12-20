proc glorpBulkFill(dst: pointer, value: cint, length: csize_t) {.importc: "glorp_bulk_fill".}
proc glorpBulkCopy(dst, source: pointer, length: csize_t) {.importc: "glorp_bulk_copy".}
{.push checks: off.}

var pool: array[48, int32]
var previous_release: array[48, int32]
var capacity: array[48, int32]
var irrigation_shortfall: array[48, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Simulates daily river-cascade dispatch under turbine ramp limits, spill events, and minimum downstream flow.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var basin: int32 = 0
  while (basin < 24):
    glorpBulkFill(addr previous_release[0], 0, csize_t(48 * 4))
    glorpBulkFill(addr irrigation_shortfall[0], 0, csize_t(48 * 4))
    var station: int32 = 0
    while (station < 48):
      capacity[station] = 11000 + (station * 1717 + basin * 1277) mod 27001
      pool[station] = capacity[station] * 2 div 3
      station = station + 1
    var day: int32 = 0
    while (day < 365):
      var upstream: int32 = 0
      var storm_cycle: int32 = (day * 13 + day div 17 + basin * 31) mod 97
      var energy: int32 = 0
      var overflow: int32 = 0
      station = 0
      while (station < 48):
        var inflow: int32 = (day * 151 + station * 83 + basin * 47) mod 989
        if (storm_cycle > 78 and (station * 19 + day * 7) mod 39 < 23):
          inflow = inflow + 1017 + storm_cycle * 43
        var demand: int32 = 850 + (station * 59 + basin * 173 + day * 23) mod 2400
        var stored: int32 = pool[station] + upstream + inflow
        var reserve: int32 = capacity[station] div 7
        var target: int32 = (stored - reserve) div 6 + station mod 11 * 73
        var release: int32 = target
        var ramp: int32 = 230 + (station * 17 + basin * 7) mod 200
        if (release > previous_release[station] + ramp):
          release = previous_release[station] + ramp
        if (release < previous_release[station] - ramp):
          release = previous_release[station] - ramp
        if (release < 0):
          release = 0
        if (release > stored):
          release = stored
        if (release > 3460):
          release = 3460
        var remaining: int32 = stored - release
        var spill: int32 = 0
        if (remaining > capacity[station]):
          spill = remaining - capacity[station]
          remaining = capacity[station]
        var supply: int32 = release + spill
        if (supply < demand):
          irrigation_shortfall[station] = irrigation_shortfall[station] + demand - supply
        var allocation: int32 = demand
        if (allocation > supply div 3):
          allocation = supply div 3
        upstream = supply - allocation
        energy = energy + release * (12 + remaining div 1024)
        overflow = overflow + spill
        pool[station] = remaining
        previous_release[station] = release
        station = station + 1
      digest = mix(digest, energy)
      digest = mix(digest, overflow)
      day = day + 1
    station = 0
    while (station < 48):
      digest = mix(digest, pool[station])
      digest = mix(digest, irrigation_shortfall[station])
      station = station + 1
    basin = basin + 1
  return digest
