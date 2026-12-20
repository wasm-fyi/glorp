using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Simulates priority train reservations across ordered track blocks with time based siding release and clearances.
    private static readonly int[] occupied_until = new int[64];
    private static readonly int[] train_runs = new int[96];
    private static readonly int[] reservation = new int[96];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var dispatch = 0;
      while (dispatch < 48) {
        var block_id = 0;
        while (block_id < 64) {
          occupied_until[block_id] = 0;
          block_id = block_id + 1;
        }
        var train = 0;
        while (train < 96) {
          train_runs[train] = (train * 19 + dispatch * 7) % 37;
          reservation[train] = 1 + (train * 29 + dispatch * 5) % 23;
          train = train + 1;
        }
        train = 0;
        while (train < 96) {
          var start = (train * 23 + dispatch * 11) % 61;
          var time_slot = train_runs[train] + train / 7;
          var span = 2 + (train * 13 + dispatch) % 17;
          var position = 0;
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

    public static int Main() => Reconcile();
}
