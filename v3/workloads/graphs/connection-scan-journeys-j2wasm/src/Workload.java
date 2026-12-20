public final class Workload {
    private static final int[] destination = new int[768];
    private static final int[] origin = new int[768];
    private static final int[] departure = new int[768];
    private static final int[] arrival = new int[768];
    private static final int[] labels = new int[48];
    private static final int[] boardings = new int[48];

    public static int benchmark() {
        int checksum = 17;
        for (int timetable = 0; timetable < 23; timetable++) {
            for (int leg = 0; leg < 768; leg++) {
                int from = (leg * 13 + timetable * 29 + leg / 17 * 7) % 48;
                int distance = 1 + (leg * 11 + timetable * 5) % 15;
                origin[leg] = from;
                destination[leg] = (from + distance) % 48;
                departure[leg] = leg * 3 + (leg + timetable) % 3;
                arrival[leg] = departure[leg] + 9 + 2 * distance + (leg * 7 + timetable) % 37;
            }

            // Connections are ordered by departure; every edge arrives strictly
            // later, so each query needs one scan and an in-place label update.
            for (int query = 0; query < 81; query++) {
                for (int stop = 0; stop < 48; stop++) {
                    labels[stop] = 8192;
                    boardings[stop] = 1024;
                }
                int source = (query * 13 + timetable * 11) % 48;
                int start = (query * 29 + timetable * 73) % 1320;
                labels[source] = start;
                boardings[source] = 0;
                for (int edge = 0; edge < 768; edge++) {
                    int from = origin[edge];
                    int to = destination[edge];
                    int walks = boardings[from] > 0 ? 4 + from % 7 : 0;
                    if (labels[from] + walks <= departure[edge]) {
                        int incomingHops = boardings[from] + 1;
                        if (arrival[edge] < labels[to] ||
                            (arrival[edge] == labels[to] && incomingHops < boardings[to])) {
                            labels[to] = arrival[edge];
                            boardings[to] = incomingHops;
                        }
                    }
                }

                for (int stop = 0; stop < 48; stop++) {
                    int result = labels[stop] == 8192 ? 41 + stop : labels[stop] - start + 101 * boardings[stop];
                    checksum = (31 * checksum + result) % 16777213;
                }
            }
        }
        return checksum;
    }
}
