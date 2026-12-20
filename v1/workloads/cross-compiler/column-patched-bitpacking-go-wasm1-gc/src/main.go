package main

var input_values [2048]int32
var full_width [33]int32
var packed_bytes [4096]int32
var patches [2048]int32
var patch_signatures [2048]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Encodes narrow integer data pages with block bit widths and a sparse table of full-width exceptions.
//go:wasmexport benchmark
func benchmark() int32 {
  var digest int32 = 17
  var page int32 = 0
  for (page < 32) {
    var pos int32 = 0
    for (pos < 2048) {
      var value int32 = (pos * 73 + page * 97 + (pos / 31) * 191) % (31 + 29 * ((pos / 128 + page) % 13))
      if ((pos * 31 + page * 13) % 97 < 4) {
        value = value + 5300 + (pos * 131 + page * 173) % 32768
      }
      input_values[pos] = value
      pos = pos + 1
    }
    var block_id int32 = 0
    var used int32 = 0
    var total_width int32 = 0
    var write_index int32 = 0
    var accumulator int32 = 0
    var factor int32 = 1
    for (block_id < 32) {
      var index int32 = block_id * 64
      var width int32 = 0
      var power int32 = 1
      var more int32 = 1
      for (more > 0) {
        var spikes int32 = 0
        var sample int32 = 0
        for (sample < 64) {
          if (input_values[index + sample] >= power) {
            spikes = spikes + 1
          }
          sample = sample + 1
        }
        if (spikes <= 8) {
          more = 0
        } else {
          width = width + 1
          power = power * 2
        }
      }
      full_width[block_id] = power
      total_width = total_width + 64 * width
      var sample int32 = 0
      for (sample < 64) {
        var value int32 = input_values[index + sample]
        accumulator = accumulator + (value % power) * factor
        factor = factor * power
        for (factor >= 256) {
          packed_bytes[write_index] = accumulator % 256
          accumulator = accumulator / 256
          factor = factor / 256
          write_index = write_index + 1
        }
        if (value >= power) {
          patches[used] = value
          patch_signatures[used] = index + sample
          used = used + 1
        }
        sample = sample + 1
      }
      block_id = block_id + 1
    }
    if (factor > 1) {
      packed_bytes[write_index] = accumulator
    }
    digest = mix(digest, total_width)
    digest = mix(digest, used)
    pos = 0
    var next_patch int32 = 0
    var read_index int32 = 0
    accumulator = 0
    factor = 1
    for (pos < 2048) {
      var width_index int32 = pos / 64
      var power int32 = full_width[width_index]
      for (factor < power) {
        accumulator = accumulator + packed_bytes[read_index] * factor
        factor = factor * 256
        read_index = read_index + 1
      }
      var value int32 = accumulator % power
      accumulator = accumulator / power
      factor = factor / power
      if (next_patch < used) {
        if (patch_signatures[next_patch] == pos) {
          value = patches[next_patch]
          next_patch = next_patch + 1
        }
      }
      digest = mix(digest, value)
      pos = pos + 1
    }
    page = page + 1
  }
  return digest
}

func main() {}
