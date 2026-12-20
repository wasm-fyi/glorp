public final class Workload {
    private static final int[] scores = new int[49152];
    private static final int[] ceilings = new int[1536];
    private static final int[] words = new int[6];
    private static final int[] topScore = new int[8];
    private static final int[] topDocument = new int[8];

    public static int benchmark() {
        int digest = 17;
        for (int edition = 0; edition < 32; edition++) {
            for (int cell = 0; cell < 1536; cell++) {
                ceilings[cell] = 0;
            }
            for (int document = 0; document < 1536; document++) {
                int length = 1 + (document * 5 + edition * 11 + document / 41) % 19;
                for (int term = 0; term < 32; term++) {
                    int frequency = (document * (17 + term * 4) + term * 43 + edition * 37 + document / 17 * 11) % 31;
                    int stored = frequency < 15 ? 0 : frequency - 14;
                    int rarity = 1 + (term * 13 + edition * 3) % 17;
                    int score = (16 * stored * rarity) / (stored + 3 + length);
                    int block = document / 32 * 32 + term;
                    scores[document * 32 + term] = score;
                    if (score > ceilings[block]) {
                        ceilings[block] = score;
                    }
                }
            }

            for (int query = 0; query < 82; query++) {
                for (int term = 0; term < 6; term++) {
                    words[term] = (term * 7 + query * 13 + edition * 17 + query / 11 * 19) % 32;
                }
                for (int rank = 0; rank < 8; rank++) {
                    topScore[rank] = -1;
                    topDocument[rank] = -1;
                }
                for (int block = 0; block < 48; block++) {
                    int bound = 0;
                    for (int term = 0; term < 6; term++) {
                        bound += ceilings[block * 32 + words[term]];
                    }
                    // Documents in a later block cannot win a score tie.
                    if (bound > topScore[7]) {
                        for (int within = 0; within < 32; within++) {
                            int document = block * 32 + within;
                            int score = 0;
                            for (int term = 0; term < 6; term++) {
                                score += scores[document * 32 + words[term]];
                            }
                            if (score > topScore[7]) {
                                int slot = 7;
                                while (slot > 0 && topScore[slot - 1] < score) {
                                    topScore[slot] = topScore[slot - 1];
                                    topDocument[slot] = topDocument[slot - 1];
                                    slot--;
                                }
                                topScore[slot] = score;
                                topDocument[slot] = document;
                            }
                        }
                    }
                }
                for (int rank = 0; rank < 8; rank++) {
                    digest = (31 * digest + 13 * topDocument[rank] + 17 * topScore[rank]) % 16777213;
                }
            }
        }
        return digest;
    }
}
