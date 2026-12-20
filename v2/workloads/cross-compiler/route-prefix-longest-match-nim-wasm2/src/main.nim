{.push checks: off.}

var branch_zero: array[8192, int32]
var branch_one: array[8192, int32]
var gateway: array[8192, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Indexes deterministic gateway prefix tables and resolves destination addresses to the longest installed prefix.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var zone: int32 = 0
  while (zone < 32):
    zeroMem(addr branch_zero[0], sizeof(branch_zero))
    zeroMem(addr branch_one[0], sizeof(branch_one))
    zeroMem(addr gateway[0], sizeof(gateway))
    var index: int32 = 8192
    var next_node: int32 = 2
    var entry_id: int32 = 0
    while (entry_id < 432):
      var address: int32 = (entry_id * 9337 + (entry_id div 17) * 9871 + zone * 9677) mod 65536
      var length: int32 = 3 + (entry_id * 37 + (entry_id div 23) * 19 + zone * 13) mod 14
      var cursor: int32 = 1
      var power: int32 = 32768
      var depth: int32 = 0
      while (depth < length):
        var bit: int32 = (address div power) mod 2
        var child: int32 = branch_zero[cursor]
        if (bit == 1):
          child = branch_one[cursor]
        if (child == 0):
          child = next_node
          next_node = next_node + 1
          if (bit == 0):
            branch_zero[cursor] = child
          else:
            branch_one[cursor] = child
        cursor = child
        power = power div 2
        depth = depth + 1
      gateway[cursor] = 1 + (entry_id * 113 + zone * 71) mod 251
      entry_id = entry_id + 1
    var query_id: int32 = 0
    while (query_id < 3072):
      var address: int32 = (query_id * 9311 + (query_id div 19) * 673 + zone * 397) mod 65536
      var depth: int32 = 0
      var cursor: int32 = 1
      var power: int32 = 32768
      var selected: int32 = 0
      var longest: int32 = 0
      while (cursor > 0 and depth < 16):
        var bit: int32 = (address div power) mod 2
        if (bit == 0):
          cursor = branch_zero[cursor]
        else:
          cursor = branch_one[cursor]
        depth = depth + 1
        if (cursor > 0):
          if (gateway[cursor] > 0):
            selected = gateway[cursor]
            longest = depth
        power = power div 2
      digest = mix(digest, selected * 32 + longest)
      query_id = query_id + 1
    zone = zone + 1
  return digest
