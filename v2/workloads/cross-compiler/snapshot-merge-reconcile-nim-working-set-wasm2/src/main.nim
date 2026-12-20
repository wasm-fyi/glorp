proc glorpBulkFill(dst: pointer, value: cint, length: csize_t) {.importc: "glorp_bulk_fill".}
proc glorpBulkCopy(dst, source: pointer, length: csize_t) {.importc: "glorp_bulk_copy".}
{.push checks: off.}

var keys: array[3072, int32]
var clocks: array[3072, int32]
var entries: array[3072, int32]
var heads: array[3, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Reconciles three ordered catalog replicas using revision precedence, deletion tombstones and streamed checksums.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var shard: int32 = 0
  while (shard < 32):
    glorpBulkFill(addr heads[0], 0, csize_t(3 * 4))
    var replica: int32 = 0
    while (replica < 3):
      var key: int32 = 0
      var index: int32 = 0
      while (index < 1024):
        key = key + (index * 29 + shard * 13 + replica * 7) mod 4
        var offset: int32 = replica * 1024 + index
        keys[offset] = key
        clocks[offset] = 1 + (key * 17 + index * 37 + shard * 13 + replica * 23) mod 213
        entries[offset] = (key * 13 + index * 19 + replica * 31) mod 107
        if ((key + replica * 7 + index) mod 11 == 0):
          entries[offset] = 0
        index = index + 1
      replica = replica + 1
    var pending: int32 = 1
    while (pending > 0):
      var key: int32 = 8192
      replica = 0
      while (replica < 3):
        var cursor: int32 = heads[replica]
        if (cursor < 1024):
          var offset: int32 = replica * 1024 + cursor
          if (keys[offset] < key):
            key = keys[offset]
        replica = replica + 1
      if (key == 8192):
        pending = 0
      else:
        var winning_clock: int32 = 0
        var winning_value: int32 = 0
        replica = 0
        while (replica < 3):
          var cursor: int32 = heads[replica]
          var reading: int32 = 1
          while (cursor < 1024 and reading > 0):
            var offset: int32 = replica * 1024 + cursor
            if (keys[offset] == key):
              if (clocks[offset] >= winning_clock):
                winning_clock = clocks[offset]
                winning_value = entries[offset]
              cursor = cursor + 1
            else:
              reading = 0
          heads[replica] = cursor
          replica = replica + 1
        if (winning_value > 0):
          digest = mix(digest, key)
          digest = mix(digest, winning_clock * 113 + winning_value)
    digest = mix(digest, shard)
    shard = shard + 1
  return digest
