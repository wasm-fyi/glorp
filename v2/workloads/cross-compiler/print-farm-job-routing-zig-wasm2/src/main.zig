var queue_head: [16]i32 = @splat(0);
var queue_tail: [16]i32 = @splat(0);
var queue_next: [3456]i32 = @splat(0);
var job_stock: [3456]i32 = @splat(0);
var job_sheets: [3456]i32 = @splat(0);
var job_duplex: [3456]i32 = @splat(0);
var job_color: [3456]i32 = @splat(0);
var machine_clock: [96]i32 = @splat(0);
var machine_stock: [96]i32 = @splat(0);
var machine_pages: [96]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&queue_head, 0);
    @memset(&machine_pages, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Routes mixed document batches through a print farm with deadline queues, paper changes and recurring service outages.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var shift: i32 = 0;
  while (shift < 16) {
    resetWorkingSet();
    var bucket: i32 = 0;
    while (bucket < 16) {
      queue_tail[@intCast(bucket)] = 0;
      bucket = bucket + 1;
    }
    var printer: i32 = 0;
    while (printer < 96) {
      machine_clock[@intCast(printer)] = @rem(((printer * 19) + (shift * 7)), 28);
      machine_stock[@intCast(printer)] = @rem((printer + shift), 8);
      printer = printer + 1;
    }
    var job: i32 = 0;
    while (job < 3456) {
      const account: i32 = @rem((((job * 193) + (@divTrunc(job, 17) * 87)) + (shift * 497)), 997);
      const due: i32 = @rem((((account * 311) + (job * 53)) + (shift * 29)), 480);
      bucket = @divTrunc(due, 30);
      job_stock[@intCast(job)] = @rem((account + @divTrunc(job, 11)), 8);
      job_sheets[@intCast(job)] = 2 + @rem(((account * 71) + (job * 59)), 889);
      job_duplex[@intCast(job)] = @rem((@divTrunc(account, 7) + job), 3);
      job_color[@intCast(job)] = @rem(((account * 3) + @divTrunc(job, 13)), 7);
      queue_next[@intCast(job)] = 0;
      if (queue_head[@intCast(bucket)] == 0) {
        queue_head[@intCast(bucket)] = job + 1;
      } else {
        queue_next[@intCast((queue_tail[@intCast(bucket)] - 1))] = job + 1;
      }
      queue_tail[@intCast(bucket)] = job + 1;
      job = job + 1;
    }
    var late: i32 = 0;
    var setups: i32 = 0;
    var cleaning: i32 = 0;
    bucket = 0;
    while (bucket < 16) {
      var token: i32 = queue_head[@intCast(bucket)];
      while (token > 0) {
        job = token - 1;
        const sheets: i32 = job_sheets[@intCast(job)];
        const stock: i32 = job_stock[@intCast(job)];
        const duplex: i32 = job_duplex[@intCast(job)];
        const color: i32 = job_color[@intCast(job)];
        var winner: i32 = 0;
        var best_end: i32 = 1000000;
        var changed_stock: i32 = 0;
        var service: i32 = 0;
        printer = 0;
        while (printer < 96) {
          const capabilities: i32 = @rem(printer, 6);
          if (((color < 4 or capabilities > 1) and (duplex < 2 or @rem(capabilities, 3) > 0))) {
            var setup: i32 = 0;
            if (machine_stock[@intCast(printer)] != stock) {
              setup = 9 + (stock * 2);
            }
            var maintenance: i32 = 0;
            if (@divTrunc(machine_pages[@intCast(printer)], 2600) != @divTrunc((machine_pages[@intCast(printer)] + sheets), 2600)) {
              maintenance = 27 + (capabilities * 3);
            }
            var throughput: i32 = 13 + @rem(((printer * 19) + (capabilities * 23)), 49);
            if (stock > 5) {
              throughput = @divTrunc(throughput, 2);
            }
            var start_time: i32 = machine_clock[@intCast(printer)];
            const release_time: i32 = bucket * 21;
            if (start_time < release_time) {
              start_time = release_time;
            }
            const finish: i32 = ((start_time + setup) + maintenance) + @divTrunc(((sheets + throughput) - 1), throughput);
            if (finish < best_end) {
              winner = printer;
              best_end = finish;
              changed_stock = setup;
              service = maintenance;
            }
          }
          printer = printer + 1;
        }
        if (best_end > ((bucket + 1) * 30)) {
          late = late + (best_end - ((bucket + 1) * 30));
        }
        if (changed_stock > 0) {
          setups = setups + 1;
        }
        if (service > 0) {
          cleaning = cleaning + 1;
        }
        machine_clock[@intCast(winner)] = best_end;
        machine_stock[@intCast(winner)] = stock;
        machine_pages[@intCast(winner)] = machine_pages[@intCast(winner)] + sheets;
        digest = mix(digest, (winner + (96 * @rem(best_end, 113))));
        token = queue_next[@intCast(job)];
      }
      bucket = bucket + 1;
    }
    digest = mix(digest, late);
    digest = mix(digest, setups);
    digest = mix(digest, cleaning);
    printer = 0;
    while (printer < 96) {
      digest = mix(digest, machine_pages[@intCast(printer)]);
      printer = printer + 1;
    }
    shift = shift + 1;
  }
  return digest;
}
