public final class Workload {
    private static final int[] keys = new int[2112];
    private static final int[] changes = new int[2112];
    private static final int[] balances = new int[64];


    public static int benchmark() {
        var digest = 17;
        for (int ledger = 0; ledger < (41); ledger++) {
            for (int key = 0; key < (64); key++) {
                balances[key] = 0;
            }
            for (int event = 0; event < (2112); event++) {
                keys[event] = (event * 13 + event / 21 * 17 + ledger * 19) % 64;
                changes[event] = (event * 41 + event / 19 * 7 + ledger * 13) % 79 - 37;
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
}
