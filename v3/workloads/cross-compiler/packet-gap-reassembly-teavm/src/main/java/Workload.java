import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Reassembles overlapping out-of-order byte ranges with contiguous delivery and duplicate tracking.
  private static final int[] received = new int[4096];
  private static final int[] payload_bytes = new int[4096];
  private static final int[] burst_order = new int[256];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int stream_id = 0;
    while (stream_id < 32) {
      int pos = 0;
      while (pos < 4096) {
        received[pos] = 0;
        payload_bytes[pos] = 0;
        pos = pos + 1;
      }
      int item = 0;
      while (item < 256) {
        burst_order[item] = (73 * item + stream_id * 31) % 256;
        item = item + 1;
      }
      item = 0;
      int delivered = 0;
      int duplicates = 0;
      while (item < 256) {
        int fragment = burst_order[item];
        int base = fragment * 16;
        int size = 16 + (fragment * 17 + stream_id * 13) % 27;
        if (base + size > 4096) {
          size = 4096 - base;
        }
        int local_pos = 0;
        while (local_pos < size) {
          pos = base + local_pos;
          if (received[pos] == 1) {
            duplicates = duplicates + 1;
          } else {
            received[pos] = 1;
            payload_bytes[pos] = (pos * 193 + (pos / 19) * 173 + stream_id * 13) % 251;
          }
          local_pos = local_pos + 1;
        }
        int open_stream = 1;
        int flushed = 0;
        while (delivered < 4096 && open_stream > 0) {
          if (received[delivered] == 1) {
            digest = mix(digest, payload_bytes[delivered]);
            delivered = delivered + 1;
            flushed = flushed + 1;
          } else {
            open_stream = 0;
          }
        }
        digest = mix(digest, flushed);
        item = item + 1;
      }
      digest = mix(digest, delivered);
      digest = mix(digest, duplicates);
      stream_id = stream_id + 1;
    }
    return digest;
  }
}
