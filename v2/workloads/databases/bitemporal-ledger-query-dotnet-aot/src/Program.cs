using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private const int VERSION_COUNT = 1056;
    private const int KEYS = 96;
    private static readonly int[] head = new int[96];
    private static readonly int[] next = new int[1056];
    private static readonly int[] begin = new int[1056];
    private static readonly int[] end = new int[1056];
    private static readonly int[] stamp = new int[1056];
    private static readonly int[] balance = new int[1056];

    private static int versionAt(int key, int effectiveDate, int revision) {
        int latest = -1;
        int version = head[key];
        while (version >= 0) {
            if (stamp[version] <= revision && begin[version] <= effectiveDate && effectiveDate < end[version]) {
                if (latest < 0 || stamp[version] > stamp[latest] ||
                    (stamp[version] == stamp[latest] && version > latest)) {
                    latest = version;
                }
            }
            version = next[version];
        }
        return latest;
    }

    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        int digest = 17;
        for (int ledger = 0; ledger < 41; ledger++) {
            for (int key = 0; key < KEYS; key++) {
                head[key] = -1;
            }
            for (int i = 0; i < VERSION_COUNT; i++) {
                int key = (i * 13 + ledger * 31) % KEYS;
                next[i] = head[key];
                head[key] = i;
                begin[i] = (i / KEYS * 31 + i % 29 * 11 + ledger * 13) % 733;
                end[i] = begin[i] + 20 + (i * 53 + ledger * 19) % 247;
                stamp[i] = (i / 17 * 7 + ledger * 43 + i % 31 * 13) % 721;
                balance[i] = (i * 331 + ledger * 131) % 16303 - 7900;
            }
            for (int q = 0; q < 913; q++) {
                int effectiveDate = (q * 37 + ledger * 19 + q / 19 * 3) % 913;
                int revision = (q * 61 + ledger * 131) % 721;
                int portfolio = (q * 23 + ledger * 11) % 12;
                int total = 0;
                int rows = 0;
                for (int account = portfolio; account < KEYS; account += 12) {
                    int version = versionAt(account, effectiveDate, revision);
                    if (version >= 0) {
                        total += balance[version];
                        rows++;
                    }
                }
                digest = (digest * 31 + total + 64000 + 131 * rows + effectiveDate) % 16777213;
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
