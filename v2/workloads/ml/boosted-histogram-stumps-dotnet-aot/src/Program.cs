using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] features = new int[2304];
    private static readonly int[] prediction = new int[384];
    private static readonly int[] residual = new int[384];
    private static readonly int[] targets = new int[384];
    private static readonly int[] bins = new int[32];
    private static readonly int[] counts = new int[32];

    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        int digest = 17;
        for (int partition = 0; partition < 23; partition++) {
            for (int row = 0; row < 384; row++) {
                prediction[row] = 0;
                for (int feature = 0; feature < 6; feature++) {
                    features[row * 6 + feature] = (row * (17 + feature * 12)
                        + row / (29 + feature * 3) * 13 + partition * 31 + feature * 7) % 32;
                }
                int temperature = features[row * 6 + 2];
                int inventory = features[row * 6 + 4];
                int season = features[row * 6 + 5];
                targets[row] = 2 * temperature + 3 * inventory + season
                    + (row * 51 + partition * 13) % 23 - 11;
            }

            // Fit shallow additive regression trees using cumulative histogram
            // gradient sums. Keep residuals in fixed point across rounds.
            for (int round = 0; round < 28; round++) {
                int allResidual = 0;
                for (int row = 0; row < 384; row++) {
                    residual[row] = targets[row] - prediction[row];
                    allResidual += residual[row];
                }
                int bestGain = -1;
                int bestColumn = 0;
                int bestBoundary = 0;
                int lowUpdate = 0;
                int highUpdate = 0;
                for (int feature = 0; feature < 6; feature++) {
                    for (int bucket = 0; bucket < 32; bucket++) {
                        bins[bucket] = 0;
                        counts[bucket] = 0;
                    }
                    for (int row = 0; row < 384; row++) {
                        int bucket = features[row * 6 + feature];
                        bins[bucket] += residual[row];
                        counts[bucket]++;
                    }
                    int lowResidual = 0;
                    int lowCount = 0;
                    for (int threshold = 0; threshold < 31; threshold++) {
                        lowResidual += bins[threshold];
                        lowCount += counts[threshold];
                        int highCount = 384 - lowCount;
                        if (lowCount >= 12 && highCount >= 12) {
                            int highResidual = allResidual - lowResidual;
                            int score = lowResidual * lowResidual / (lowCount + 7)
                                + highResidual * highResidual / (highCount + 7);
                            if (score > bestGain) {
                                bestGain = score;
                                bestColumn = feature;
                                bestBoundary = threshold;
                                lowUpdate = lowResidual / (2 * lowCount + 7);
                                highUpdate = highResidual / (2 * highCount + 7);
                            }
                        }
                    }
                }
                for (int row = 0; row < 384; row++) {
                    prediction[row] += features[row * 6 + bestColumn] <= bestBoundary ? lowUpdate : highUpdate;
                }
                digest = (digest * 31 + bestGain % 2119 + bestColumn * 71 + bestBoundary) % 16777213;
            }
            for (int row = 0; row < 384; row++) {
                digest = (digest * 31 + 101 + prediction[row]) % 16777213;
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
