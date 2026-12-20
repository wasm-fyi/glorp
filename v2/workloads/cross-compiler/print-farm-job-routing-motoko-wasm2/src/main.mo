import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Routes mixed document batches through a print farm with deadline queues, paper changes and recurring service outages.
let queue_head = Prim.Array_init<Int32>(16, 0);
let queue_tail = Prim.Array_init<Int32>(16, 0);
let queue_next = Prim.Array_init<Int32>(3456, 0);
let job_stock = Prim.Array_init<Int32>(3456, 0);
let job_sheets = Prim.Array_init<Int32>(3456, 0);
let job_duplex = Prim.Array_init<Int32>(3456, 0);
let job_color = Prim.Array_init<Int32>(3456, 0);
let machine_clock = Prim.Array_init<Int32>(96, 0);
let machine_stock = Prim.Array_init<Int32>(96, 0);
let machine_pages = Prim.Array_init<Int32>(96, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var shift : Int32 = 0;
  while (shift < 16) {
    var bucket : Int32 = 0;
    while (bucket < 16) {
      queue_head[toIndex(bucket)] := 0;
      queue_tail[toIndex(bucket)] := 0;
      bucket := bucket + 1;
    };
    var printer : Int32 = 0;
    while (printer < 96) {
      machine_clock[toIndex(printer)] := (printer * 19 + shift * 7) % 28;
      machine_stock[toIndex(printer)] := (printer + shift) % 8;
      machine_pages[toIndex(printer)] := 0;
      printer := printer + 1;
    };
    var job : Int32 = 0;
    while (job < 3456) {
      var account : Int32 = (job * 193 + (job / 17) * 87 + shift * 497) % 997;
      var due : Int32 = (account * 311 + job * 53 + shift * 29) % 480;
      bucket := due / 30;
      job_stock[toIndex(job)] := (account + job / 11) % 8;
      job_sheets[toIndex(job)] := 2 + (account * 71 + job * 59) % 889;
      job_duplex[toIndex(job)] := (account / 7 + job) % 3;
      job_color[toIndex(job)] := (account * 3 + job / 13) % 7;
      queue_next[toIndex(job)] := 0;
      if (queue_head[toIndex(bucket)] == 0) {
        queue_head[toIndex(bucket)] := job + 1;
      } else {
        queue_next[toIndex((queue_tail[toIndex(bucket)] - 1))] := job + 1;
      };
      queue_tail[toIndex(bucket)] := job + 1;
      job := job + 1;
    };
    var late : Int32 = 0;
    var setups : Int32 = 0;
    var cleaning : Int32 = 0;
    bucket := 0;
    while (bucket < 16) {
      var token : Int32 = queue_head[toIndex(bucket)];
      while (token > 0) {
        job := token - 1;
        var sheets : Int32 = job_sheets[toIndex(job)];
        var stock : Int32 = job_stock[toIndex(job)];
        var duplex : Int32 = job_duplex[toIndex(job)];
        var color : Int32 = job_color[toIndex(job)];
        var winner : Int32 = 0;
        var best_end : Int32 = 1000000;
        var changed_stock : Int32 = 0;
        var service : Int32 = 0;
        printer := 0;
        while (printer < 96) {
          var capabilities : Int32 = printer % 6;
          if ((color < 4 or capabilities > 1) and (duplex < 2 or capabilities % 3 > 0)) {
            var setup : Int32 = 0;
            if (machine_stock[toIndex(printer)] != stock) {
              setup := 9 + stock * 2;
            };
            var maintenance : Int32 = 0;
            if (machine_pages[toIndex(printer)] / 2600 != (machine_pages[toIndex(printer)] + sheets) / 2600) {
              maintenance := 27 + capabilities * 3;
            };
            var throughput : Int32 = 13 + (printer * 19 + capabilities * 23) % 49;
            if (stock > 5) {
              throughput := throughput / 2;
            };
            var start_time : Int32 = machine_clock[toIndex(printer)];
            var release_time : Int32 = bucket * 21;
            if (start_time < release_time) {
              start_time := release_time;
            };
            var finish : Int32 = start_time + setup + maintenance + (sheets + throughput - 1) / throughput;
            if (finish < best_end) {
              winner := printer;
              best_end := finish;
              changed_stock := setup;
              service := maintenance;
            };
          };
          printer := printer + 1;
        };
        if (best_end > (bucket + 1) * 30) {
          late := late + (best_end - (bucket + 1) * 30);
        };
        if (changed_stock > 0) {
          setups := setups + 1;
        };
        if (service > 0) {
          cleaning := cleaning + 1;
        };
        machine_clock[toIndex(winner)] := best_end;
        machine_stock[toIndex(winner)] := stock;
        machine_pages[toIndex(winner)] := machine_pages[toIndex(winner)] + sheets;
        digest := mix(digest, winner + 96 * (best_end % 113));
        token := queue_next[toIndex(job)];
      };
      bucket := bucket + 1;
    };
    digest := mix(digest, late);
    digest := mix(digest, setups);
    digest := mix(digest, cleaning);
    printer := 0;
    while (printer < 96) {
      digest := mix(digest, machine_pages[toIndex(printer)]);
      printer := printer + 1;
    };
    shift := shift + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
