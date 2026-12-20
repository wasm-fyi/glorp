using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Flood-fills the air around a voxel part to distinguish exposed surfaces from sealed cavities.
    private static readonly int[] voxels = new int[13824];
    private static readonly int[] accessible = new int[13824];
    private static readonly int[] queue = new int[13824];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var part = 0;
      while (part < 24) {
        var cell = 0;
        while (cell < 13824) {
          var x = cell % 24;
          var y = (cell / 24) % 24;
          var z = cell / 576;
          var ax = x - 11;
          var ay = y - 11;
          var az = z - 11;
          var radius = ax * ax + ay * ay + az * az;
          var shell = 0;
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
        var read_index = 0;
        var write_index = 1;
        accessible[0] = 1;
        queue[0] = 0;
        var sides = 0;
        while (read_index < write_index) {
          cell = queue[read_index];
          var x_2 = cell % 24;
          var y_2 = (cell / 24) % 24;
          var z_2 = cell / 576;
          var direction = 0;
          while (direction < 6) {
            var neighbor = cell;
            if (direction == 0 && x_2 > 0) {
              neighbor = cell - 1;
            } else if (direction == 1 && x_2 < 23) {
              neighbor = cell + 1;
            } else if (direction == 2 && y_2 > 0) {
              neighbor = cell - 24;
            } else if (direction == 3 && y_2 < 23) {
              neighbor = cell + 24;
            } else if (direction == 4 && z_2 > 0) {
              neighbor = cell - 576;
            } else if (direction == 5 && z_2 < 23) {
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
        var enclosed = 0;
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

    public static int Main() => Reconcile();
}
