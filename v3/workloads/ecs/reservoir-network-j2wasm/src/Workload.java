public final class Workload {
    private static final int[] stored = new int[1536];
    private static final int[] capacity = new int[1536];
    private static final int[] overflow = new int[1536];
    private static final int[] exported = new int[1536];
    private static final int[] receipts = new int[1536];

    public static int benchmark() {
        for (int basin = 0; basin < 1536; basin++) {
            stored[basin] = 14 + basin * 11 % 95;
            capacity[basin] = 130 + basin * 17 % 113;
            overflow[basin] = 0;
            exported[basin] = 0;
        }
        int checksum = 17;
        for (int tick = 0; tick < 72; tick++) {
            for (int basin = 0; basin < 1536; basin++) {
                receipts[basin] = 0;
            }
            // Compute releases from pre-transfer water levels; apply receipts only
            // after all upstream structures have discharged this tick.
            for (int basin = 0; basin < 1536; basin++) {
                int rain = (13 * tick + 19 * basin + 7 * (basin / 17)) % 41;
                int water = stored[basin] + rain - (basin + tick) % 5;
                if (water < 0) {
                    water = 0;
                }
                int spill = water - capacity[basin];
                if (spill < 0) {
                    spill = 0;
                }
                overflow[basin] += spill;
                int release = spill;
                if (water > capacity[basin] / 2) {
                    release += 8 + basin % 19 + basin % 9;
                }
                stored[basin] = water - release;
                if (basin % 23 == 0) {
                    exported[basin] += release;
                } else {
                    receipts[(29 * basin + 17) % 1536] += release;
                }
            }
            int digest = 17 + tick;
            for (int basin = 0; basin < 1536; basin++) {
                stored[basin] += receipts[basin];
                digest = (31 * digest + 5 * stored[basin] + 7 * exported[basin] + 3 * overflow[basin]) % 16777213;
            }
            checksum = (31 * checksum + digest) % 16777213;
        }
        return checksum;
    }
}
