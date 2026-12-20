module main

__global (
    queue_head []int
    queue_tail []int
    queue_next []int
    job_stock []int
    job_sheets []int
    job_duplex []int
    job_color []int
    machine_clock []int
    machine_stock []int
    machine_pages []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Routes mixed document batches through a print farm with deadline queues, paper changes and recurring service outages.
@[export: 'benchmark']
fn benchmark() int {
    if queue_head.len == 0 {
        queue_head = []int{len: 16, init: 0}
    }
    if queue_tail.len == 0 {
        queue_tail = []int{len: 16, init: 0}
    }
    if queue_next.len == 0 {
        queue_next = []int{len: 3456, init: 0}
    }
    if job_stock.len == 0 {
        job_stock = []int{len: 3456, init: 0}
    }
    if job_sheets.len == 0 {
        job_sheets = []int{len: 3456, init: 0}
    }
    if job_duplex.len == 0 {
        job_duplex = []int{len: 3456, init: 0}
    }
    if job_color.len == 0 {
        job_color = []int{len: 3456, init: 0}
    }
    if machine_clock.len == 0 {
        machine_clock = []int{len: 96, init: 0}
    }
    if machine_stock.len == 0 {
        machine_stock = []int{len: 96, init: 0}
    }
    if machine_pages.len == 0 {
        machine_pages = []int{len: 96, init: 0}
    }
  mut digest := 17
  mut shift := 0
  for shift < 16 {
    mut bucket := 0
    for bucket < 16 {
      queue_head[bucket] = 0
      queue_tail[bucket] = 0
      bucket = bucket + 1
    }
    mut printer := 0
    for printer < 96 {
      machine_clock[printer] = (printer * 19 + shift * 7) % 28
      machine_stock[printer] = (printer + shift) % 8
      machine_pages[printer] = 0
      printer = printer + 1
    }
    mut job := 0
    for job < 3456 {
      mut account := (job * 193 + (job / 17) * 87 + shift * 497) % 997
      mut due := (account * 311 + job * 53 + shift * 29) % 480
      bucket = due / 30
      job_stock[job] = (account + job / 11) % 8
      job_sheets[job] = 2 + (account * 71 + job * 59) % 889
      job_duplex[job] = (account / 7 + job) % 3
      job_color[job] = (account * 3 + job / 13) % 7
      queue_next[job] = 0
      if queue_head[bucket] == 0 {
        queue_head[bucket] = job + 1
      } else {
        queue_next[(queue_tail[bucket] - 1)] = job + 1
      }
      queue_tail[bucket] = job + 1
      job = job + 1
    }
    mut late := 0
    mut setups := 0
    mut cleaning := 0
    bucket = 0
    for bucket < 16 {
      mut token := queue_head[bucket]
      for token > 0 {
        job = token - 1
        mut sheets := job_sheets[job]
        mut stock := job_stock[job]
        mut duplex := job_duplex[job]
        mut color := job_color[job]
        mut winner := 0
        mut best_end := 1000000
        mut changed_stock := 0
        mut service := 0
        printer = 0
        for printer < 96 {
          mut capabilities := printer % 6
          if (color < 4 || capabilities > 1) && (duplex < 2 || capabilities % 3 > 0) {
            mut setup := 0
            if machine_stock[printer] != stock {
              setup = 9 + stock * 2
            }
            mut maintenance := 0
            if machine_pages[printer] / 2600 != (machine_pages[printer] + sheets) / 2600 {
              maintenance = 27 + capabilities * 3
            }
            mut throughput := 13 + (printer * 19 + capabilities * 23) % 49
            if stock > 5 {
              throughput = throughput / 2
            }
            mut start_time := machine_clock[printer]
            mut release_time := bucket * 21
            if start_time < release_time {
              start_time = release_time
            }
            mut finish := start_time + setup + maintenance + (sheets + throughput - 1) / throughput
            if finish < best_end {
              winner = printer
              best_end = finish
              changed_stock = setup
              service = maintenance
            }
          }
          printer = printer + 1
        }
        if best_end > (bucket + 1) * 30 {
          late = late + (best_end - (bucket + 1) * 30)
        }
        if changed_stock > 0 {
          setups = setups + 1
        }
        if service > 0 {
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
    for printer < 96 {
      digest = mix(digest, machine_pages[printer])
      printer = printer + 1
    }
    shift = shift + 1
  }
  return digest
}
