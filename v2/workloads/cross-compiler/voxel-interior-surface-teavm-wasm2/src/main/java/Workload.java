import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Flood-fills the air around a voxel part to distinguish exposed surfaces from sealed cavities.
  private static final int[] voxels = new int[13824];
  private static final int[] accessible = new int[13824];
  private static final int[] queue = new int[13824];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int part = 0;
    while (part < 24) {
      int cell = 0;
      while (cell < 13824) {
        int x = cell % 24;
        int y = (cell / 24) % 24;
        int z = cell / 576;
        int ax = x - 11;
        int ay = y - 11;
        int az = z - 11;
        int radius = ax * ax + ay * ay + az * az;
        int shell = 0;
        if (radius >= 31 + part % 11 && radius < 88 + part % 21) {
          shell = 1;
        }
        if ((x * 31 + y * 19 + z * 37 + part * 13) % 97 < 5 && radius < 133) {
          shell = 1;
        }
        if ((x + part) % 7 == 0 && (y + 2 * part) % 5 == 0) {
          shell = 0;
        }
        voxels[cell] = shell;
        accessible[cell] = 0;
        cell = cell + 1;
      }
      int read_index = 0;
      int write_index = 1;
      accessible[0] = 1;
      queue[0] = 0;
      int sides = 0;
      while (read_index < write_index) {
        cell = queue[read_index];
        int x = cell % 24;
        int y = (cell / 24) % 24;
        int z = cell / 576;
        int direction = 0;
        while (direction < 6) {
          int neighbor = cell;
          if (direction == 0 && x > 0) {
            neighbor = cell - 1;
          } else if (direction == 1 && x < 23) {
            neighbor = cell + 1;
          } else if (direction == 2 && y > 0) {
            neighbor = cell - 24;
          } else if (direction == 3 && y < 23) {
            neighbor = cell + 24;
          } else if (direction == 4 && z > 0) {
            neighbor = cell - 576;
          } else if (direction == 5 && z < 23) {
            neighbor = cell + 576;
          }
          if (voxels[neighbor] == 1) {
            sides = sides + 1;
          } else if (accessible[neighbor] == 0) {
            accessible[neighbor] = 1;
            queue[write_index] = neighbor;
            write_index = write_index + 1;
          }
          direction = direction + 1;
        }
        read_index = read_index + 1;
      }
      int enclosed = 0;
      cell = 0;
      while (cell < 13824) {
        if (voxels[cell] == 0 && accessible[cell] == 0) {
          enclosed = enclosed + 1;
        }
        cell = cell + 1;
      }
      digest = mix(digest, sides);
      digest = mix(digest, write_index);
      digest = mix(digest, enclosed);
      part = part + 1;
    }
    return digest;
  }
}
