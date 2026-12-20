import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Decodes noisy equipment telemetry using an eight-state hidden Markov model and full Viterbi traceback.
  private static final int[] previous_cost = new int[8];
  private static final int[] step_cost = new int[8];
  private static final int[] backtrace = new int[12288];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int session = 0;
    while (session < 16) {
      int state = 0;
      while (state < 8) {
        previous_cost[state] = ((state + session) % 8) * 17;
        state = state + 1;
      }
      int tick = 0;
      while (tick < 1536) {
        int hidden = (tick / 21 + session + (tick / 93) * 5) % 8;
        int observed = (hidden * 13 + 5 + (tick * 19 + session * 7) % 11) % 37;
        if (tick % 19 < 3) {
          observed = (tick * 31 + session * 13) % 37;
        }
        state = 0;
        while (state < 8) {
          int emission = observed - (state * 13 + 10) % 37;
          int choice = 0;
          int best = 10000000;
          int prior = 0;
          while (prior < 8) {
            int change = (8 + state - prior) % 8;
            int cost = previous_cost[prior] + change * change + 3;
            if (change == 7) {
              cost = previous_cost[prior] + 6;
            }
            if (cost < best) {
              best = cost;
              choice = prior;
            }
            prior = prior + 1;
          }
          step_cost[state] = best + emission * emission;
          backtrace[tick * 8 + state] = choice;
          state = state + 1;
        }
        state = 0;
        while (state < 8) {
          previous_cost[state] = step_cost[state];
          state = state + 1;
        }
        tick = tick + 1;
      }
      int best_state = 0;
      state = 1;
      while (state < 8) {
        if (previous_cost[state] < previous_cost[best_state]) {
          best_state = state;
        }
        state = state + 1;
      }
      digest = mix(digest, previous_cost[best_state]);
      while (tick > 0) {
        tick = tick - 1;
        digest = mix(digest, best_state);
        best_state = backtrace[tick * 8 + best_state];
      }
      session = session + 1;
    }
    return digest;
  }
}
