using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] direct = new int[1024];
    private static readonly int[] closure = new int[1024];


    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int plan = 0; plan < (371); plan++) {
            for (int source = 0; source < (32); source++) {
                for (int target = 0; target < (32); target++) {
                    var relationship = target > source &&
                        (source * 13 + target * 19 + plan * 41 + source * target) % 83 < 8 + plan % 23;
                    direct[source * 32 + target] = ((relationship) ? (1) : (0));
                    closure[source * 32 + target] = direct[source * 32 + target];
                }
            }
            for (int update = 30; update >= 0; update--) {
                for (int child = update + 1; child < (32); child++) {
                    if (direct[update * 32 + child] != 0) {
                        for (int descendant = child + 1; descendant < (32); descendant++) {
                            if (closure[child * 32 + descendant] != 0) {
                                closure[update * 32 + descendant] = 1;
                            }
                        }
                    }
                }
            }
            for (int step = 0; step < (32); step++) {
                for (int dependency = step + 1; dependency < (32); dependency++) {
                    if (direct[step * 32 + dependency] == 0) {
                        continue;
                    }
                    var covered = false;
                    for (int child = step + 1; child < (dependency); child++) {
                        if (direct[step * 32 + child] != 0 && closure[child * 32 + dependency] != 0) {
                            covered = true;
                            break;
                        }
                    }
                    if (!covered) {
                        digest = (digest * 31 + 11 * step + 17 * dependency) % 16777213;
                    }
                }
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
