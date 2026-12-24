function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Routes mixed document batches through a print farm with deadline queues, paper changes and recurring service outages.
const queue_head = new Int32Array(new ArrayBuffer(4 * 16), 0, 16)
const queue_tail = new Int32Array(new ArrayBuffer(4 * 16), 0, 16)
const queue_next = new Int32Array(new ArrayBuffer(4 * 3456), 0, 3456)
const job_stock = new Int32Array(new ArrayBuffer(4 * 3456), 0, 3456)
const job_sheets = new Int32Array(new ArrayBuffer(4 * 3456), 0, 3456)
const job_duplex = new Int32Array(new ArrayBuffer(4 * 3456), 0, 3456)
const job_color = new Int32Array(new ArrayBuffer(4 * 3456), 0, 3456)
const machine_clock = new Int32Array(new ArrayBuffer(4 * 96), 0, 96)
const machine_stock = new Int32Array(new ArrayBuffer(4 * 96), 0, 96)
const machine_pages = new Int32Array(new ArrayBuffer(4 * 96), 0, 96)

function __workloadChecksum() {
  let digest = 17
  let shift = 0
  while (shift < 16) {
    let bucket = 0
    while (bucket < 16) {
      queue_head[bucket] = 0
      queue_tail[bucket] = 0
      bucket = bucket + 1
    }
    let printer = 0
    while (printer < 96) {
      machine_clock[printer] = (printer * 19 + shift * 7) % 28
      machine_stock[printer] = (printer + shift) % 8
      machine_pages[printer] = 0
      printer = printer + 1
    }
    let job = 0
    while (job < 3456) {
      let account = (job * 193 + quot(job, 17) * 87 + shift * 497) % 997
      let due = (account * 311 + job * 53 + shift * 29) % 480
      bucket = quot(due, 30)
      job_stock[job] = (account + quot(job, 11)) % 8
      job_sheets[job] = 2 + (account * 71 + job * 59) % 889
      job_duplex[job] = (quot(account, 7) + job) % 3
      job_color[job] = (account * 3 + quot(job, 13)) % 7
      queue_next[job] = 0
      if (queue_head[bucket] == 0) {
        queue_head[bucket] = job + 1
      } else {
        queue_next[(queue_tail[bucket] - 1)] = job + 1
      }
      queue_tail[bucket] = job + 1
      job = job + 1
    }
    let late = 0
    let setups = 0
    let cleaning = 0
    bucket = 0
    while (bucket < 16) {
      let token = queue_head[bucket]
      while (token > 0) {
        job = token - 1
        let sheets = job_sheets[job]
        let stock = job_stock[job]
        let duplex = job_duplex[job]
        let color = job_color[job]
        let winner = 0
        let best_end = 1000000
        let changed_stock = 0
        let service = 0
        printer = 0
        while (printer < 96) {
          let capabilities = printer % 6
          if ((color < 4 || capabilities > 1) && (duplex < 2 || capabilities % 3 > 0)) {
            let setup = 0
            if (machine_stock[printer] != stock) {
              setup = 9 + stock * 2
            }
            let maintenance = 0
            if (quot(machine_pages[printer], 2600) != quot(machine_pages[printer] + sheets, 2600)) {
              maintenance = 27 + capabilities * 3
            }
            let throughput = 13 + (printer * 19 + capabilities * 23) % 49
            if (stock > 5) {
              throughput = quot(throughput, 2)
            }
            let start_time = machine_clock[printer]
            let release_time = bucket * 21
            if (start_time < release_time) {
              start_time = release_time
            }
            let finish = start_time + setup + maintenance + quot(sheets + throughput - 1, throughput)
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
    while (printer < 96) {
      digest = mix(digest, machine_pages[printer])
      printer = printer + 1
    }
    shift = shift + 1
  }
  return digest
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
