public final class Workload {
    private static final int[] ringLength = new int[1536];
    private static final int[] ringArrival = new int[1536];
    private static final int[] head = new int[24];
    private static final int[] size = new int[24];
    private static final int[] deficit = new int[24];
    private static final int[] dropped = new int[24];
    private static final int[] transmitted = new int[24];

    public static int benchmark() {
        int digest = 17;
        for (int link = 0; link < 27; link++) {
            for (int queue = 0; queue < 24; queue++) {
                head[queue] = 0;
                size[queue] = 0;
                deficit[queue] = 0;
                dropped[queue] = 0;
                transmitted[queue] = 0;
            }
            int cursor = 0;
            for (int tick = 0; tick < 553; tick++) {
                for (int queue = 0; queue < 24; queue++) {
                    int arrivalCount = (queue * 17 + tick * 19 + (tick / 7) * 43 + link * 23) % 5;
                    for (int arrival = 0; arrival < arrivalCount; arrival++) {
                        int packet = 53 + (tick * 37 + 113 * queue + arrival * 89 + link * 61) % 1217;
                        if (size[queue] == 64) {
                            dropped[queue]++;
                        } else {
                            int slot = 64 * queue + (head[queue] + size[queue]) % 64;
                            ringLength[slot] = packet;
                            ringArrival[slot] = tick;
                            size[queue]++;
                        }
                    }
                }

                // Visit each class once, carrying unused service credit across
                // visits. A partial packet is never transmitted.
                int capacity = 6589 + (tick * 137 + link * 317) % 5231;
                for (int visited = 0; visited < 24; visited++) {
                    int queue = (cursor + visited) % 24;
                    int quantum = 170 + 59 * (queue % 7) + link % 17;
                    int limit = 17 + queue % 13;
                    if (size[queue] > 0) {
                        deficit[queue] += quantum;
                    }
                    int sending = 1;
                    while (size[queue] > 0 && sending == 1) {
                        int slot = 64 * queue + head[queue];
                        int age = tick - ringArrival[slot];
                        int length = ringLength[slot];
                        if (age > limit) {
                            dropped[queue]++;
                            head[queue] = (head[queue] + 1) % 64;
                            size[queue]--;
                        } else if (length > deficit[queue] || length > capacity) {
                            sending = 0;
                        } else {
                            deficit[queue] -= length;
                            capacity -= length;
                            transmitted[queue] += length;
                            digest = (31 * digest + length + 13 * queue + 7 * age) % 16777213;
                            head[queue] = (head[queue] + 1) % 64;
                            size[queue]--;
                        }
                    }
                    if (size[queue] == 0) {
                        deficit[queue] = 0;
                    }
                }
                cursor = (cursor + 1) % 24;
            }
            for (int queue = 0; queue < 24; queue++) {
                digest = (31 * digest + transmitted[queue] + 11 * dropped[queue] + 7 * size[queue]) % 16777213;
            }
        }
        return digest;
    }
}
