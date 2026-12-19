module datasets;

import math_util;

@nogc nothrow:

enum uint NUM_CLIENTS = 20;
enum uint SAMPLES_PER_CLIENT = 32;
enum uint TEST_SAMPLES = 200;
enum uint NUM_CLASSES = 4;
enum uint FEAT_DIM = 16; // 15 features + 1 bias
enum uint MODEL_DIM = NUM_CLASSES * FEAT_DIM; // 64 parameters

struct FedDataset {
    double[NUM_CLIENTS * SAMPLES_PER_CLIENT * FEAT_DIM] train_x;
    uint[NUM_CLIENTS * SAMPLES_PER_CLIENT] train_y;
    double[TEST_SAMPLES * FEAT_DIM] test_x;
    uint[TEST_SAMPLES] test_y;
}

void generate_federated_dataset(ref FedDataset ds, ulong seed) {
    ulong rng = seed;

    // 4 well-separated class prototypes in R^15
    double[NUM_CLASSES * (FEAT_DIM - 1)] proto;
    for (uint c = 0; c < NUM_CLASSES; c++) {
        for (uint f = 0; f < FEAT_DIM - 1; f++) {
            double v = 0.25 * next_normal(rng);
            if ((f % NUM_CLASSES) == c) {
                v += 1.85;
            }
            proto[c * (FEAT_DIM - 1) + f] = v;
        }
    }

    // Generate non-IID client shards (each client biased toward 2 primary classes)
    for (uint k = 0; k < NUM_CLIENTS; k++) {
        uint primary = k % NUM_CLASSES;
        uint secondary = (k + 1) % NUM_CLASSES;
        for (uint s = 0; s < SAMPLES_PER_CLIENT; s++) {
            uint idx = k * SAMPLES_PER_CLIENT + s;
            uint cls;
            double r = next_uniform(rng);
            if (r < 0.45) cls = primary;
            else if (r < 0.75) cls = secondary;
            else cls = cast(uint)(splitmix64(rng) % NUM_CLASSES);

            ds.train_y[idx] = cls;
            for (uint f = 0; f < FEAT_DIM - 1; f++) {
                ds.train_x[idx * FEAT_DIM + f] = proto[cls * (FEAT_DIM - 1) + f] + 0.55 * next_normal(rng);
            }
            ds.train_x[idx * FEAT_DIM + (FEAT_DIM - 1)] = 1.0;
        }
    }

    // Balanced global test set
    for (uint s = 0; s < TEST_SAMPLES; s++) {
        uint cls = s % NUM_CLASSES;
        ds.test_y[s] = cls;
        for (uint f = 0; f < FEAT_DIM - 1; f++) {
            ds.test_x[s * FEAT_DIM + f] = proto[cls * (FEAT_DIM - 1) + f] + 0.55 * next_normal(rng);
        }
        ds.test_x[s * FEAT_DIM + (FEAT_DIM - 1)] = 1.0;
    }
}
