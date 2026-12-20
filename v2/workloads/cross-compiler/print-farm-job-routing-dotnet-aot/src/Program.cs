using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Routes mixed document batches through a print farm with deadline queues, paper changes and recurring service outages.
    private static readonly int[] queue_head = new int[16];
    private static readonly int[] queue_tail = new int[16];
    private static readonly int[] queue_next = new int[3456];
    private static readonly int[] job_stock = new int[3456];
    private static readonly int[] job_sheets = new int[3456];
    private static readonly int[] job_duplex = new int[3456];
    private static readonly int[] job_color = new int[3456];
    private static readonly int[] machine_clock = new int[96];
    private static readonly int[] machine_stock = new int[96];
    private static readonly int[] machine_pages = new int[96];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var shift = 0;
      while (shift < 16) {
        var bucket = 0;
        while (bucket < 16) {
          queue_head[bucket] = 0;
          queue_tail[bucket] = 0;
          bucket = bucket + 1;
        }
        var printer = 0;
        while (printer < 96) {
          machine_clock[printer] = (printer * 19 + shift * 7) % 28;
          machine_stock[printer] = (printer + shift) % 8;
          machine_pages[printer] = 0;
          printer = printer + 1;
        }
        var job = 0;
        while (job < 3456) {
          var account = (job * 193 + (job / 17) * 87 + shift * 497) % 997;
          var due = (account * 311 + job * 53 + shift * 29) % 480;
          bucket = due / 30;
          job_stock[job] = (account + job / 11) % 8;
          job_sheets[job] = 2 + (account * 71 + job * 59) % 889;
          job_duplex[job] = (account / 7 + job) % 3;
          job_color[job] = (account * 3 + job / 13) % 7;
          queue_next[job] = 0;
          if (queue_head[bucket] == 0) {
            queue_head[bucket] = job + 1;
          } else {
            queue_next[(queue_tail[bucket] - 1)] = job + 1;
          }
          queue_tail[bucket] = job + 1;
          job = job + 1;
        }
        var late = 0;
        var setups = 0;
        var cleaning = 0;
        bucket = 0;
        while (bucket < 16) {
          var token = queue_head[bucket];
          while (token > 0) {
            job = token - 1;
            var sheets = job_sheets[job];
            var stock = job_stock[job];
            var duplex = job_duplex[job];
            var color = job_color[job];
            var winner = 0;
            var best_end = 1000000;
            var changed_stock = 0;
            var service = 0;
            printer = 0;
            while (printer < 96) {
              var capabilities = printer % 6;
              if ((color < 4 || capabilities > 1) && (duplex < 2 || capabilities % 3 > 0)) {
                var setup = 0;
                if (machine_stock[printer] != stock) {
                  setup = 9 + stock * 2;
                }
                var maintenance = 0;
                if (machine_pages[printer] / 2600 != (machine_pages[printer] + sheets) / 2600) {
                  maintenance = 27 + capabilities * 3;
                }
                var throughput = 13 + (printer * 19 + capabilities * 23) % 49;
                if (stock > 5) {
                  throughput = throughput / 2;
                }
                var start_time = machine_clock[printer];
                var release_time = bucket * 21;
                if (start_time < release_time) {
                  start_time = release_time;
                }
                var finish = start_time + setup + maintenance + (sheets + throughput - 1) / throughput;
                if (finish < best_end) {
                  winner = printer;
                  best_end = finish;
                  changed_stock = setup;
                  service = maintenance;
                }
              }
              printer = printer + 1;
            }
            if (best_end > (bucket + 1) * 30) {
              late = late + (best_end - (bucket + 1) * 30);
            }
            if (changed_stock > 0) {
              setups = setups + 1;
            }
            if (service > 0) {
              cleaning = cleaning + 1;
            }
            machine_clock[winner] = best_end;
            machine_stock[winner] = stock;
            machine_pages[winner] = machine_pages[winner] + sheets;
            digest = mix(digest, winner + 96 * (best_end % 113));
            token = queue_next[job];
          }
          bucket = bucket + 1;
        }
        digest = mix(digest, late);
        digest = mix(digest, setups);
        digest = mix(digest, cleaning);
        printer = 0;
        while (printer < 96) {
          digest = mix(digest, machine_pages[printer]);
          printer = printer + 1;
        }
        shift = shift + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
