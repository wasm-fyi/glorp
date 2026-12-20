{.push checks: off.}

var recent: array[384, int32]
var exact: array[4096, int32]
var hashed: array[1024, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Tracks duplicate sensor sessions with three counting-filter projections and an exact active-window audit.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var site: int32 = 0
  while (site < 30):
    var pos: int32 = 0
    while (pos < 1024):
      hashed[pos] = 0
      pos = pos + 1
    pos = 0
    while (pos < 4096):
      exact[pos] = 0
      pos = pos + 1
    var packet: int32 = 0
    var predicted: int32 = 0
    var duplicate: int32 = 0
    var false_positive: int32 = 0
    while (packet < 8192):
      var slot: int32 = packet mod 384
      if (packet >= 384):
        var previous_id: int32 = recent[slot]
        var a: int32 = (previous_id * 73 + (previous_id div 13) * 31 + site * 29) mod 1024
        var b: int32 = (previous_id * 19 + (previous_id div 31) * 47 + site * 17) mod 1024
        var c: int32 = (previous_id * 47 + (previous_id div 11) * 73 + site * 13) mod 1024
        hashed[a] = hashed[a] - 1
        hashed[b] = hashed[b] - 1
        hashed[c] = hashed[c] - 1
        exact[previous_id] = exact[previous_id] - 1
      var device_id: int32 = (packet * 193 + (packet div 17) * 71 + site * 83) mod 4096
      if ((packet * 71 + site * 29) mod 83 < 34):
        device_id = (packet * 53 + (packet div 23) * 71 + site * 17) mod 384
      var a: int32 = (device_id * 73 + (device_id div 13) * 31 + site * 29) mod 1024
      var b: int32 = (device_id * 19 + (device_id div 31) * 47 + site * 17) mod 1024
      var c: int32 = (device_id * 47 + (device_id div 11) * 73 + site * 13) mod 1024
      if (hashed[a] > 0 and hashed[b] > 0 and hashed[c] > 0):
        predicted = predicted + 1
        if (exact[device_id] == 0):
          false_positive = false_positive + 1
      if (exact[device_id] > 0):
        duplicate = duplicate + 1
      hashed[a] = hashed[a] + 1
      hashed[b] = hashed[b] + 1
      hashed[c] = hashed[c] + 1
      exact[device_id] = exact[device_id] + 1
      recent[slot] = device_id
      if (packet mod 67 == 0):
        digest = mix(digest, predicted)
        digest = mix(digest, duplicate)
        digest = mix(digest, false_positive)
      packet = packet + 1
    digest = mix(digest, predicted)
    digest = mix(digest, duplicate)
    digest = mix(digest, false_positive)
    site = site + 1
  return digest
