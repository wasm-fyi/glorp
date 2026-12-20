public final class Workload {
    private static final int[] head = new int[96];
    private static final int[] from = new int[192];
    private static final int[] tail = new int[192];
    private static final int[] to = new int[192];
    private static final int[] incoming = new int[96];
    private static final int[] incomingNext = new int[192];
    private static final int[] stack = new int[96];
    private static final int[] work = new int[96];
    private static final int[] seen = new int[96];
    private static final int[] order = new int[96];
    private static final int[] rank = new int[96];
    private static final int[] dominator = new int[96];
    private static final int[] frontier = new int[9216];

    private static void link(int index, int source, int target) {
        from[index] = source;
        to[index] = target;
        tail[index] = head[source];
        head[source] = index;
        incomingNext[index] = incoming[target];
        incoming[target] = index;
    }

    private static int intersect(int a, int b) {
        while (a != b) {
            while (rank[a] > rank[b]) {
                a = dominator[a];
            }
            while (rank[b] > rank[a]) {
                b = dominator[b];
            }
        }
        return a;
    }

    public static int benchmark() {
        int digest = 17;
        for (int code = 0; code < 36; code++) {
            for (int block = 0; block < 96; block++) {
                head[block] = -1;
                incoming[block] = -1;
                seen[block] = 0;
                dominator[block] = -1;
            }
            for (int slot = 0; slot < 9216; slot++) {
                frontier[slot] = 0;
            }
            int edges = 0;
            for (int block = 0; block < 95; block++) {
                link(edges, block, block + 1);
                edges++;
                int jump = 1 + (37 * block + 19 * code + 11 * (block / 7)) % 95;
                if (jump != block && jump != block + 1 && (block + code) % 5 != 0) {
                    link(edges, block, jump);
                    edges++;
                }
            }

            // Build reverse postorder using an explicit DFS stack so that
            // back edges and shared successors both preserve the traversal.
            int depth = 0;
            int finished = 0;
            stack[0] = 0;
            work[0] = head[0];
            seen[0] = 1;
            while (depth >= 0) {
                int edge = work[depth];
                if (edge < 0) {
                    int block = stack[depth];
                    order[finished] = block;
                    rank[block] = 95 - finished;
                    finished++;
                    depth--;
                } else {
                    work[depth] = tail[edge];
                    int target = to[edge];
                    if (seen[target] == 0) {
                        seen[target] = 1;
                        depth++;
                        stack[depth] = target;
                        work[depth] = head[target];
                    }
                }
            }

            dominator[0] = 0;
            int changed = 1;
            while (changed == 1) {
                changed = 0;
                for (int index = 94; index >= 0; index--) {
                    int block = order[index];
                    int candidate = -1;
                    int edge = incoming[block];
                    while (edge >= 0) {
                        int predecessor = from[edge];
                        if (dominator[predecessor] >= 0) {
                            candidate = candidate < 0 ? predecessor : intersect(predecessor, candidate);
                        }
                        edge = incomingNext[edge];
                    }
                    if (candidate != dominator[block]) {
                        dominator[block] = candidate;
                        changed = 1;
                    }
                }
            }
            for (int block = 1; block < 96; block++) {
                int edge = incoming[block];
                if (incomingNext[edge] >= 0) {
                    while (edge >= 0) {
                        int runner = from[edge];
                        while (runner != dominator[block]) {
                            frontier[96 * runner + block] = 1;
                            runner = dominator[runner];
                        }
                        edge = incomingNext[edge];
                    }
                }
            }
            for (int block = 0; block < 96; block++) {
                digest = (31 * digest + dominator[block] + block) % 16777213;
                for (int join = 0; join < 96; join++) {
                    if (frontier[96 * block + join] != 0) {
                        digest = (31 * digest + join * 3 + 7) % 16777213;
                    }
                }
            }
        }
        return digest;
    }
}
