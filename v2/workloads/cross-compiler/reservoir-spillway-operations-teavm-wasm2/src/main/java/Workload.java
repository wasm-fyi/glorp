import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Simulates daily river-cascade dispatch under turbine ramp limits, spill events, and minimum downstream flow.
  private static final int[] pool = new int[48];
  private static final int[] previous_release = new int[48];
  private static final int[] capacity = new int[48];
  private static final int[] irrigation_shortfall = new int[48];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int basin = 0;
    while (basin < 24) {
      int station = 0;
      while (station < 48) {
        capacity[station] = 11000 + (station * 1717 + basin * 1277) % 27001;
        pool[station] = capacity[station] * 2 / 3;
        previous_release[station] = 0;
        irrigation_shortfall[station] = 0;
        station = station + 1;
      }
      int day = 0;
      while (day < 365) {
        int upstream = 0;
        int storm_cycle = (day * 13 + day / 17 + basin * 31) % 97;
        int energy = 0;
        int overflow = 0;
        station = 0;
        while (station < 48) {
          int inflow = (day * 151 + station * 83 + basin * 47) % 989;
          if (storm_cycle > 78 && (station * 19 + day * 7) % 39 < 23) {
            inflow = inflow + 1017 + storm_cycle * 43;
          }
          int demand = 850 + (station * 59 + basin * 173 + day * 23) % 2400;
          int stored = pool[station] + upstream + inflow;
          int reserve = capacity[station] / 7;
          int target = (stored - reserve) / 6 + station % 11 * 73;
          int release = target;
          int ramp = 230 + (station * 17 + basin * 7) % 200;
          if (release > previous_release[station] + ramp) {
            release = previous_release[station] + ramp;
          }
          if (release < previous_release[station] - ramp) {
            release = previous_release[station] - ramp;
          }
          if (release < 0) {
            release = 0;
          }
          if (release > stored) {
            release = stored;
          }
          if (release > 3460) {
            release = 3460;
          }
          int remaining = stored - release;
          int spill = 0;
          if (remaining > capacity[station]) {
            spill = remaining - capacity[station];
            remaining = capacity[station];
          }
          int supply = release + spill;
          if (supply < demand) {
            irrigation_shortfall[station] = irrigation_shortfall[station] + demand - supply;
          }
          int allocation = demand;
          if (allocation > supply / 3) {
            allocation = supply / 3;
          }
          upstream = supply - allocation;
          energy = energy + release * (12 + remaining / 1024);
          overflow = overflow + spill;
          pool[station] = remaining;
          previous_release[station] = release;
          station = station + 1;
        }
        digest = mix(digest, energy);
        digest = mix(digest, overflow);
        day = day + 1;
      }
      station = 0;
      while (station < 48) {
        digest = mix(digest, pool[station]);
        digest = mix(digest, irrigation_shortfall[station]);
        station = station + 1;
      }
      basin = basin + 1;
    }
    return digest;
  }
}
