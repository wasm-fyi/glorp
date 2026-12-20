{.push checks: off.}

var timestamps: array[3072, int32]
var codes: array[3072, int32]
var amounts: array[3072, int32]
var active: array[96, int32]
var total_value: array[96, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Joins observations across timestamp streams with a sliding keyed window and independent value sums.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var scenario: int32 = 0
  while (scenario < 35):
    zeroMem(addr active[0], sizeof(active))
    zeroMem(addr total_value[0], sizeof(total_value))
    var key: int32 = 96
    var sensor_time: int32 = 0
    var item: int32 = 0
    while (item < 3072):
      sensor_time = sensor_time + (item * 17 + scenario * 23 + (item div 19) * 31) mod 9
      timestamps[item] = sensor_time
      codes[item] = (item * 119 + scenario * 61 + (item div 13) * 31) mod 96
      amounts[item] = 2 + (item * 97 + scenario * 23) mod 193
      item = item + 1
    var lower: int32 = 0
    var upper: int32 = 0
    var query_time: int32 = 0
    var query_id: int32 = 0
    while (query_id < 2048):
      query_time = query_time + (query_id * 29 + scenario * 47 + (query_id div 17) * 13) mod 13
      var until: int32 = query_time + 15
      var after: int32 = query_time - 35
      var adding: int32 = 1
      while (upper < 3072 and adding > 0):
        if (timestamps[upper] <= until):
          key = codes[upper]
          active[key] = active[key] + 1
          total_value[key] = total_value[key] + amounts[upper]
          upper = upper + 1
        else:
          adding = 0
      var removing: int32 = 1
      while (lower < upper and removing > 0):
        if (timestamps[lower] < after):
          key = codes[lower]
          active[key] = active[key] - 1
          total_value[key] = total_value[key] - amounts[lower]
          lower = lower + 1
        else:
          removing = 0
      key = (query_id * 71 + (query_id div 9) * 41 + scenario * 131) mod 96
      digest = mix(digest, active[key])
      digest = mix(digest, total_value[key])
      query_id = query_id + 1
    scenario = scenario + 1
  return digest
