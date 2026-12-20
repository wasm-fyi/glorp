{.push checks: off.}

var active_heap: array[2048, int32]
var start_heads: array[720, int32]
var event_links: array[2048, int32]
var release_times: array[2048, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Assigns rooms to recurring meeting intervals using start-time buckets and a binary heap of release times.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var day: int32 = 0
  while (day < 24):
    var minute: int32 = 0
    while (minute < 720):
      start_heads[minute] = 0
      minute = minute + 1
    var event_id: int32 = 1
    while (event_id < 2048):
      var start: int32 = (event_id * 101 + (event_id mod 17) * day * 13) mod 720
      if (event_id mod 5 < 2):
        start = 220 + event_id mod 96
      event_links[event_id] = start_heads[start]
      start_heads[start] = event_id
      release_times[event_id] = start + 5 + (event_id * 19 + day * 11) mod 125
      event_id = event_id + 1
    var used: int32 = 0
    var peak: int32 = 0
    minute = 0
    while (minute < 720):
      var removing: int32 = 1
      while (removing > 0):
        if (used == 0):
          removing = 0
        elif (active_heap[0] > minute):
          removing = 0
        else:
          used = used - 1
          var replacement: int32 = active_heap[used]
          var slot: int32 = 0
          var fixing: int32 = 1
          while (fixing > 0):
            var child: int32 = 2 * slot + 1
            if (child >= used):
              fixing = 0
            else:
              if (child + 1 < used):
                if (active_heap[child + 1] < active_heap[child]):
                  child = child + 1
              if (active_heap[child] >= replacement):
                fixing = 0
              else:
                active_heap[slot] = active_heap[child]
                slot = child
          active_heap[slot] = replacement
      event_id = start_heads[minute]
      while (event_id > 0):
        var release: int32 = release_times[event_id]
        var slot: int32 = used
        var fixing: int32 = 1
        while (slot > 0 and fixing > 0):
          var parent: int32 = (slot - 1) div 2
          if (active_heap[parent] <= release):
            fixing = 0
          else:
            active_heap[slot] = active_heap[parent]
            slot = parent
        active_heap[slot] = release
        used = used + 1
        if (used > peak):
          peak = used
        event_id = event_links[event_id]
      digest = mix(digest, used)
      minute = minute + 1
    digest = mix(digest, peak)
    day = day + 1
  return digest
