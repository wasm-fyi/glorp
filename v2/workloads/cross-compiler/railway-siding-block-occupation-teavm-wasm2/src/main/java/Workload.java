import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Simulates priority train reservations across ordered track blocks with time based siding release and clearances.
  private static final int[] occupied_until = new int[64];
  private static final int[] train_runs = new int[96];
  private static final int[] reservation = new int[96];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int dispatch = 0;
    while (dispatch < 48) {
      int block_id = 0;
      while (block_id < 64) {
        occupied_until[block_id] = 0;
        block_id = block_id + 1;
      }
      int train = 0;
      while (train < 96) {
        train_runs[train] = (train * 19 + dispatch * 7) % 37;
        reservation[train] = 1 + (train * 29 + dispatch * 5) % 23;
        train = train + 1;
      }
      train = 0;
      while (train < 96) {
        int start = (train * 23 + dispatch * 11) % 61;
        int time_slot = train_runs[train] + train / 7;
        int span = 2 + (train * 13 + dispatch) % 17;
        int position = 0;
        while (position < span) {
          block_id = (start + position * (1 + train % 4)) % 64;
          if (occupied_until[block_id] > time_slot) {
            time_slot = occupied_until[block_id];
          }
          time_slot = time_slot + 1 + reservation[train] % 4;
          occupied_until[block_id] = time_slot + 2 + reservation[train];
          position = position + 1;
        }
        digest = mix(digest, time_slot);
        train = train + 1;
      }
      block_id = 0;
      while (block_id < 64) {
        digest = mix(digest, occupied_until[block_id]);
        block_id = block_id + 1;
      }
      dispatch = dispatch + 1;
    }
    return digest;
  }
}
