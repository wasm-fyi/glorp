{.push checks: off.}

var queue_head: array[16, int32]
var queue_tail: array[16, int32]
var queue_next: array[3456, int32]
var job_stock: array[3456, int32]
var job_sheets: array[3456, int32]
var job_duplex: array[3456, int32]
var job_color: array[3456, int32]
var machine_clock: array[96, int32]
var machine_stock: array[96, int32]
var machine_pages: array[96, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Routes mixed document batches through a print farm with deadline queues, paper changes and recurring service outages.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var shift: int32 = 0
  while (shift < 16):
    zeroMem(addr queue_head[0], sizeof(queue_head))
    zeroMem(addr machine_pages[0], sizeof(machine_pages))
    var bucket: int32 = 0
    while (bucket < 16):
      queue_tail[bucket] = 0
      bucket = bucket + 1
    var printer: int32 = 0
    while (printer < 96):
      machine_clock[printer] = (printer * 19 + shift * 7) mod 28
      machine_stock[printer] = (printer + shift) mod 8
      printer = printer + 1
    var job: int32 = 0
    while (job < 3456):
      var account: int32 = (job * 193 + (job div 17) * 87 + shift * 497) mod 997
      var due: int32 = (account * 311 + job * 53 + shift * 29) mod 480
      bucket = due div 30
      job_stock[job] = (account + job div 11) mod 8
      job_sheets[job] = 2 + (account * 71 + job * 59) mod 889
      job_duplex[job] = (account div 7 + job) mod 3
      job_color[job] = (account * 3 + job div 13) mod 7
      queue_next[job] = 0
      if (queue_head[bucket] == 0):
        queue_head[bucket] = job + 1
      else:
        queue_next[(queue_tail[bucket] - 1)] = job + 1
      queue_tail[bucket] = job + 1
      job = job + 1
    var late: int32 = 0
    var setups: int32 = 0
    var cleaning: int32 = 0
    bucket = 0
    while (bucket < 16):
      var token: int32 = queue_head[bucket]
      while (token > 0):
        job = token - 1
        var sheets: int32 = job_sheets[job]
        var stock: int32 = job_stock[job]
        var duplex: int32 = job_duplex[job]
        var color: int32 = job_color[job]
        var winner: int32 = 0
        var best_end: int32 = 1000000
        var changed_stock: int32 = 0
        var service: int32 = 0
        printer = 0
        while (printer < 96):
          var capabilities: int32 = printer mod 6
          if ((color < 4 or capabilities > 1) and (duplex < 2 or capabilities mod 3 > 0)):
            var setup: int32 = 0
            if (machine_stock[printer] != stock):
              setup = 9 + stock * 2
            var maintenance: int32 = 0
            if (machine_pages[printer] div 2600 != (machine_pages[printer] + sheets) div 2600):
              maintenance = 27 + capabilities * 3
            var throughput: int32 = 13 + (printer * 19 + capabilities * 23) mod 49
            if (stock > 5):
              throughput = throughput div 2
            var start_time: int32 = machine_clock[printer]
            var release_time: int32 = bucket * 21
            if (start_time < release_time):
              start_time = release_time
            var finish: int32 = start_time + setup + maintenance + (sheets + throughput - 1) div throughput
            if (finish < best_end):
              winner = printer
              best_end = finish
              changed_stock = setup
              service = maintenance
          printer = printer + 1
        if (best_end > (bucket + 1) * 30):
          late = late + (best_end - (bucket + 1) * 30)
        if (changed_stock > 0):
          setups = setups + 1
        if (service > 0):
          cleaning = cleaning + 1
        machine_clock[winner] = best_end
        machine_stock[winner] = stock
        machine_pages[winner] = machine_pages[winner] + sheets
        digest = mix(digest, winner + 96 * (best_end mod 113))
        token = queue_next[job]
      bucket = bucket + 1
    digest = mix(digest, late)
    digest = mix(digest, setups)
    digest = mix(digest, cleaning)
    printer = 0
    while (printer < 96):
      digest = mix(digest, machine_pages[printer])
      printer = printer + 1
    shift = shift + 1
  return digest
