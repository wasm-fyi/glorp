public final class Workload {
    private static final int[] heights = new int[2576];
    private static final int[] cuts = new int[4];

    private static int interpolate(int start, int finish, int threshold) {
        if (start == finish) {
            return 0;
        }
        return (threshold - start) * 64 / (finish - start);
    }

    private static int addSegment(int digest, int start, int finish, int cell) {
        return (digest * 31 + start * 13 + finish * 17 + cell) % 16777213;
    }

    public static int benchmark() {
        int digest = 17;
        for (int map = 0; map < 39; map++) {
            for (int y = 0; y < 46; y++) {
                for (int x = 0; x < 56; x++) {
                    int basin = (x - 20) * (x - 20) + (y - 29) * (y - 29);
                    int ridge = (x * 11 + y * 17 + map * 19) % 61;
                    int terrain = (basin + y * 31 + x * y * 2 + map * 29) % 317;
                    heights[y * 56 + x] = terrain - 100 + ridge;
                }
            }
            for (int level = 0; level < 7; level++) {
                int threshold = -24 + level * 41 + map % 11;
                for (int y = 0; y < 45; y++) {
                    for (int x = 0; x < 55; x++) {
                        int cell = y * 56 + x;
                        int topLeft = heights[cell];
                        int topRight = heights[cell + 1];
                        int bottomLeft = heights[cell + 56];
                        int bottomRight = heights[cell + 57];
                        int count = 0;
                        if ((topLeft >= threshold) != (topRight >= threshold)) {
                            cuts[count] = interpolate(topLeft, topRight, threshold);
                            count++;
                        }
                        if ((topRight >= threshold) != (bottomRight >= threshold)) {
                            cuts[count] = 65 + interpolate(topRight, bottomRight, threshold);
                            count++;
                        }
                        if ((bottomRight >= threshold) != (bottomLeft >= threshold)) {
                            cuts[count] = 130 + interpolate(bottomRight, bottomLeft, threshold);
                            count++;
                        }
                        if ((bottomLeft >= threshold) != (topLeft >= threshold)) {
                            cuts[count] = 195 + interpolate(bottomLeft, topLeft, threshold);
                            count++;
                        }
                        if (count == 2) {
                            digest = addSegment(digest, cuts[0], cuts[1], cell);
                        } else if (count == 4) {
                            boolean interiorHigh = topLeft + topRight + bottomLeft + bottomRight >= 4 * threshold;
                            if (interiorHigh == (topLeft >= threshold)) {
                                digest = addSegment(digest, cuts[0], cuts[1], cell);
                                digest = addSegment(digest, cuts[2], cuts[3], cell);
                            } else {
                                digest = addSegment(digest, cuts[0], cuts[3], cell);
                                digest = addSegment(digest, cuts[1], cuts[2], cell);
                            }
                        }
                    }
                }
                digest = (31 * digest + threshold + 100) % 16777213;
            }
        }
        return digest;
    }
}
