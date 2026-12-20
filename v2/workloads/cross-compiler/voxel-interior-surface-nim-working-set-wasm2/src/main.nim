proc glorpBulkFill(dst: pointer, value: cint, length: csize_t) {.importc: "glorp_bulk_fill".}
proc glorpBulkCopy(dst, source: pointer, length: csize_t) {.importc: "glorp_bulk_copy".}
{.push checks: off.}

var voxels: array[13824, int32]
var accessible: array[13824, int32]
var queue: array[13824, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Flood-fills the air around a voxel part to distinguish exposed surfaces from sealed cavities.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var part: int32 = 0
  while (part < 24):
    glorpBulkFill(addr accessible[0], 0, csize_t(13824 * 4))
    var cell: int32 = 0
    while (cell < 13824):
      var x: int32 = cell mod 24
      var y: int32 = (cell div 24) mod 24
      var z: int32 = cell div 576
      var ax: int32 = x - 11
      var ay: int32 = y - 11
      var az: int32 = z - 11
      var radius: int32 = ax * ax + ay * ay + az * az
      var shell: int32 = 0
      if (radius >= 31 + part mod 11 and radius < 88 + part mod 21):
        shell = 1
      if ((x * 31 + y * 19 + z * 37 + part * 13) mod 97 < 5 and radius < 133):
        shell = 1
      if ((x + part) mod 7 == 0 and (y + 2 * part) mod 5 == 0):
        shell = 0
      voxels[cell] = shell
      cell = cell + 1
    var read_index: int32 = 0
    var write_index: int32 = 1
    accessible[0] = 1
    queue[0] = 0
    var sides: int32 = 0
    while (read_index < write_index):
      cell = queue[read_index]
      var x: int32 = cell mod 24
      var y: int32 = (cell div 24) mod 24
      var z: int32 = cell div 576
      var direction: int32 = 0
      while (direction < 6):
        var neighbor: int32 = cell
        if (direction == 0 and x > 0):
          neighbor = cell - 1
        elif (direction == 1 and x < 23):
          neighbor = cell + 1
        elif (direction == 2 and y > 0):
          neighbor = cell - 24
        elif (direction == 3 and y < 23):
          neighbor = cell + 24
        elif (direction == 4 and z > 0):
          neighbor = cell - 576
        elif (direction == 5 and z < 23):
          neighbor = cell + 576
        if (voxels[neighbor] == 1):
          sides = sides + 1
        elif (accessible[neighbor] == 0):
          accessible[neighbor] = 1
          queue[write_index] = neighbor
          write_index = write_index + 1
        direction = direction + 1
      read_index = read_index + 1
    var enclosed: int32 = 0
    cell = 0
    while (cell < 13824):
      if (voxels[cell] == 0 and accessible[cell] == 0):
        enclosed = enclosed + 1
      cell = cell + 1
    digest = mix(digest, sides)
    digest = mix(digest, write_index)
    digest = mix(digest, enclosed)
    part = part + 1
  return digest
