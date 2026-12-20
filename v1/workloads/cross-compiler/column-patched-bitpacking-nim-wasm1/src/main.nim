{.push checks: off.}

var input_values: array[2048, int32]
var full_width: array[33, int32]
var packed_bytes: array[4096, int32]
var patches: array[2048, int32]
var patch_signatures: array[2048, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Encodes narrow integer data pages with block bit widths and a sparse table of full-width exceptions.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var page: int32 = 0
  while (page < 32):
    var pos: int32 = 0
    while (pos < 2048):
      var value: int32 = (pos * 73 + page * 97 + (pos div 31) * 191) mod (31 + 29 * ((pos div 128 + page) mod 13))
      if ((pos * 31 + page * 13) mod 97 < 4):
        value = value + 5300 + (pos * 131 + page * 173) mod 32768
      input_values[pos] = value
      pos = pos + 1
    var block_id: int32 = 0
    var used: int32 = 0
    var total_width: int32 = 0
    var write_index: int32 = 0
    var accumulator: int32 = 0
    var factor: int32 = 1
    while (block_id < 32):
      var index: int32 = block_id * 64
      var width: int32 = 0
      var power: int32 = 1
      var more: int32 = 1
      while (more > 0):
        var spikes: int32 = 0
        var sample: int32 = 0
        while (sample < 64):
          if (input_values[index + sample] >= power):
            spikes = spikes + 1
          sample = sample + 1
        if (spikes <= 8):
          more = 0
        else:
          width = width + 1
          power = power * 2
      full_width[block_id] = power
      total_width = total_width + 64 * width
      var sample: int32 = 0
      while (sample < 64):
        var value: int32 = input_values[index + sample]
        accumulator = accumulator + (value mod power) * factor
        factor = factor * power
        while (factor >= 256):
          packed_bytes[write_index] = accumulator mod 256
          accumulator = accumulator div 256
          factor = factor div 256
          write_index = write_index + 1
        if (value >= power):
          patches[used] = value
          patch_signatures[used] = index + sample
          used = used + 1
        sample = sample + 1
      block_id = block_id + 1
    if (factor > 1):
      packed_bytes[write_index] = accumulator
    digest = mix(digest, total_width)
    digest = mix(digest, used)
    pos = 0
    var next_patch: int32 = 0
    var read_index: int32 = 0
    accumulator = 0
    factor = 1
    while (pos < 2048):
      var width_index: int32 = pos div 64
      var power: int32 = full_width[width_index]
      while (factor < power):
        accumulator = accumulator + packed_bytes[read_index] * factor
        factor = factor * 256
        read_index = read_index + 1
      var value: int32 = accumulator mod power
      accumulator = accumulator div power
      factor = factor div power
      if (next_patch < used):
        if (patch_signatures[next_patch] == pos):
          value = patches[next_patch]
          next_patch = next_patch + 1
      digest = mix(digest, value)
      pos = pos + 1
    page = page + 1
  return digest
