package main

queue_head: [16]i32
queue_tail: [16]i32
queue_next: [3456]i32
job_stock: [3456]i32
job_sheets: [3456]i32
job_duplex: [3456]i32
job_color: [3456]i32
machine_clock: [96]i32
machine_stock: [96]i32
machine_pages: [96]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Routes mixed document batches through a print farm with deadline queues, paper changes and recurring service outages.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  shift: i32 = 0
  for (shift < 16) {
    bucket: i32 = 0
    for (bucket < 16) {
      queue_head[bucket] = 0
      queue_tail[bucket] = 0
      bucket = bucket + 1
    }
    printer: i32 = 0
    for (printer < 96) {
      machine_clock[printer] = (printer * 19 + shift * 7) % 28
      machine_stock[printer] = (printer + shift) % 8
      machine_pages[printer] = 0
      printer = printer + 1
    }
    job: i32 = 0
    for (job < 3456) {
      account: i32 = (job * 193 + (job / 17) * 87 + shift * 497) % 997
      due: i32 = (account * 311 + job * 53 + shift * 29) % 480
      bucket = due / 30
      job_stock[job] = (account + job / 11) % 8
      job_sheets[job] = 2 + (account * 71 + job * 59) % 889
      job_duplex[job] = (account / 7 + job) % 3
      job_color[job] = (account * 3 + job / 13) % 7
      queue_next[job] = 0
      if (queue_head[bucket] == 0) {
        queue_head[bucket] = job + 1
      } else {
        queue_next[(queue_tail[bucket] - 1)] = job + 1
      }
      queue_tail[bucket] = job + 1
      job = job + 1
    }
    late: i32 = 0
    setups: i32 = 0
    cleaning: i32 = 0
    bucket = 0
    for (bucket < 16) {
      token: i32 = queue_head[bucket]
      for (token > 0) {
        job = token - 1
        sheets: i32 = job_sheets[job]
        stock: i32 = job_stock[job]
        duplex: i32 = job_duplex[job]
        color: i32 = job_color[job]
        winner: i32 = 0
        best_end: i32 = 1000000
        changed_stock: i32 = 0
        service: i32 = 0
        printer = 0
        for (printer < 96) {
          capabilities: i32 = printer % 6
          if ((color < 4 || capabilities > 1) && (duplex < 2 || capabilities % 3 > 0)) {
            setup: i32 = 0
            if (machine_stock[printer] != stock) {
              setup = 9 + stock * 2
            }
            maintenance: i32 = 0
            if (machine_pages[printer] / 2600 != (machine_pages[printer] + sheets) / 2600) {
              maintenance = 27 + capabilities * 3
            }
            throughput: i32 = 13 + (printer * 19 + capabilities * 23) % 49
            if (stock > 5) {
              throughput = throughput / 2
            }
            start_time: i32 = machine_clock[printer]
            release_time: i32 = bucket * 21
            if (start_time < release_time) {
              start_time = release_time
            }
            finish: i32 = start_time + setup + maintenance + (sheets + throughput - 1) / throughput
            if (finish < best_end) {
              winner = printer
              best_end = finish
              changed_stock = setup
              service = maintenance
            }
          }
          printer = printer + 1
        }
        if (best_end > (bucket + 1) * 30) {
          late = late + (best_end - (bucket + 1) * 30)
        }
        if (changed_stock > 0) {
          setups = setups + 1
        }
        if (service > 0) {
          cleaning = cleaning + 1
        }
        machine_clock[winner] = best_end
        machine_stock[winner] = stock
        machine_pages[winner] = machine_pages[winner] + sheets
        digest = mix(digest, winner + 96 * (best_end % 113))
        token = queue_next[job]
      }
      bucket = bucket + 1
    }
    digest = mix(digest, late)
    digest = mix(digest, setups)
    digest = mix(digest, cleaning)
    printer = 0
    for (printer < 96) {
      digest = mix(digest, machine_pages[printer])
      printer = printer + 1
    }
    shift = shift + 1
  }
  return digest
}
