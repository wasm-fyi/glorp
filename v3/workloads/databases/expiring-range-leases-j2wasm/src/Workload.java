public final class Workload {
    private static final int[] lockedBy = new int[576];
    private static final int[] start = new int[2401];
    private static final int[] length = new int[2401];
    private static final int[] inactiveAt = new int[2401];
    private static final int[] timer = new int[2496];
    private static final int[] timerNext = new int[2401];
    private static final int[] timerLease = new int[2401];

    private static void revoke(int lease) {
        for (int i = 0; i < length[lease]; i++) {
            lockedBy[start[lease] + i] = 0;
        }
        inactiveAt[lease] = 0;
    }

    private static void schedule(int event, int owner, int end) {
        timerNext[event] = timer[end];
        timerLease[event] = owner;
        timer[end] = event;
        inactiveAt[owner] = end;
    }

    public static int benchmark() {
        int digest = 17;
        for (int trace = 0; trace < 31; trace++) {
            for (int position = 0; position < 576; position++) {
                lockedBy[position] = 0;
            }
            for (int event = 0; event < 2496; event++) {
                timer[event] = 0;
            }
            for (int request = 0; request < 2401; request++) {
                inactiveAt[request] = 0;
            }

            // Expiry events hold the lease token. A stale event from a renewed
            // or released token cannot clear a later owner's range.
            for (int tick = 1; tick <= 2400; tick++) {
                int event = timer[tick];
                while (event != 0) {
                    int token = timerLease[event];
                    if (inactiveAt[token] == tick) {
                        revoke(token);
                        digest = (31 * digest + 3 * token + 19) % 16777213;
                    }
                    event = timerNext[event];
                }
                int action = (tick * 61 + trace * 17 + tick / 19) % 13;
                int previous = tick - 1 - (tick * 13 + trace * 59) % 37;
                if (action < 2) {
                    if (previous > 0 && inactiveAt[previous] > tick) {
                        revoke(previous);
                        digest = (31 * digest + 7 * previous + 37) % 16777213;
                    } else {
                        digest = (31 * digest + 17) % 16777213;
                    }
                } else if (action < 4) {
                    if (previous > 0 && inactiveAt[previous] > tick) {
                        int ttl = 3 + (tick * 17 + trace * 31) % 49;
                        int expires = inactiveAt[previous] + 1;
                        if (tick + ttl > expires) {
                            expires = tick + ttl;
                        }
                        schedule(tick, previous, expires);
                        digest = (31 * digest + 5 * previous + expires) % 16777213;
                    } else {
                        digest = (31 * digest + 23) % 16777213;
                    }
                } else {
                    int width = 1 + (tick * 19 + trace * 3) % 23;
                    int offset = (tick * 37 + trace * 11 + (tick / 71) * 17) % (576 - width);
                    int conflict = 0;
                    for (int i = 0; i < width; i++) {
                        if (lockedBy[offset + i] != 0) {
                            conflict++;
                        }
                    }
                    if (conflict == 0) {
                        start[tick] = offset;
                        length[tick] = width;
                        int ttl = 5 + (tick * 31 + trace * 13) % 41;
                        schedule(tick, tick, tick + ttl);
                        for (int i = 0; i < width; i++) {
                            lockedBy[offset + i] = tick;
                        }
                        digest = (31 * digest + 11 * width + offset + ttl) % 16777213;
                    } else {
                        digest = (31 * digest + 13 * conflict + offset) % 16777213;
                    }
                }
            }
            for (int pos = 0; pos < 576; pos++) {
                digest = (31 * digest + lockedBy[pos] + pos) % 16777213;
            }
        }
        return digest;
    }
}
