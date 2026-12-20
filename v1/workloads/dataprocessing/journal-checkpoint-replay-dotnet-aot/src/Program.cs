using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] keys = new int[2112];
    private static readonly int[] changes = new int[2112];
    private static readonly int[] balances = new int[64];


    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int ledger = 0; ledger < (41); ledger++) {
            for (int key = 0; key < (64); key++) {
                balances[key] = 0;
            }
            for (int fixture_event = 0; fixture_event < (2112); fixture_event++) {
                keys[fixture_event] = (fixture_event * 13 + fixture_event / 21 * 17 + ledger * 19) % 64;
                changes[fixture_event] = (fixture_event * 41 + fixture_event / 19 * 7 + ledger * 13) % 79 - 37;
            }
            var applied = 0;
            for (int query = 0; query < (132); query++) {
                var checkpoint = (query * 79 + query / 17 * 53 + ledger * 23) % 2112;
                while (applied < checkpoint) {
                    balances[keys[applied]] += changes[applied];
                    applied++;
                }
                while (applied > checkpoint) {
                    applied--;
                    balances[keys[applied]] -= changes[applied];
                }
                for (int i = 0; i < (8); i++) {
                    var key = (query * 3 + i * 13 + ledger * 7) % 64;
                    digest = (digest * 31 + 11 * key + balances[key] + 50000) % 16777213;
                }
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
