{.push checks: off.}

var energy: array[192, int32]
var price: array[193, int32]
var cheaper: array[193, int32]
var station_stack: array[193, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Plans minimum-cost fleet charging with next-cheaper station indexes and a hard battery capacity.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var route: int32 = 0
  while (route < 32):
    var i: int32 = 0
    var capacity: int32 = 30 + route mod 11
    while (i < 192):
      energy[i] = 2 + (i * 17 + route * 11 + (i div 9) * 23) mod 13
      price[i] = 3 + (i * 31 + route * 23 + (i div 11) * 17) mod 113
      i = i + 1
    price[192] = 0
    station_stack[0] = 192
    var used: int32 = 1
    i = 192
    while (i > 0):
      i = i - 1
      var dropping: int32 = 1
      while (used > 0 and dropping > 0):
        var ahead: int32 = station_stack[used - 1]
        if (price[ahead] >= price[i]):
          used = used - 1
        else:
          dropping = 0
      cheaper[i] = station_stack[used - 1]
      station_stack[used] = i
      used = used + 1
    var stored: int32 = 0
    var expense: int32 = 0
    i = 0
    while (i < 192):
      var desired: int32 = 0
      var j: int32 = i
      while (j < cheaper[i] and desired < capacity):
        desired = desired + energy[j]
        j = j + 1
      if (desired > capacity):
        desired = capacity
      if (desired > stored):
        expense = expense + (desired - stored) * price[i]
        stored = desired
      stored = stored - energy[i]
      i = i + 1
    digest = mix(digest, expense)
    route = route + 1
  return digest
