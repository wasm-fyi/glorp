module cdef_dir;

import frame_gen;

// AV1 directional division table (840 / line_length) for 8 directions
const int[8] DIV_TABLE = { 840, 420, 280, 210, 168, 140, 120, 105 };

fn int find_dir_8x8(short* img, int stride, int* var_out) {
    // 8 directions x 15 projection lines
    int[15][8] partial;
    for (int d = 0; d < 8; d++) {
        for (int k = 0; k < 15; k++) {
            partial[d][k] = 0;
        }
    }

    // Center pixels around 128 and project onto the 8 AV1 angles using SIMD128 int[<4>]
    for (int i = 0; i < 8; i++) {
        short* row = img + i * stride;
        int[<4>] v0 = { (int)row[0] - 128, (int)row[1] - 128, (int)row[2] - 128, (int)row[3] - 128 };
        int[<4>] v1 = { (int)row[4] - 128, (int)row[5] - 128, (int)row[6] - 128, (int)row[7] - 128 };

        // Accumulate horizontal (dir 6) directly via SIMD vector lane reduction
        int row_sum = v0[0] + v0[1] + v0[2] + v0[3] + v1[0] + v1[1] + v1[2] + v1[3];
        partial[6][i] += row_sum;

        // Vertical (dir 2) using SIMD vector additions
        for (int j = 0; j < 4; j++) {
            int x0 = v0[j];
            int x1 = v1[j];
            int j0 = j;
            int j1 = j + 4;

            // Dir 0: 45 deg (i + j)
            partial[0][i + j0] += x0;
            partial[0][i + j1] += x1;
            // Dir 1: 63 deg (i + j/2)
            partial[1][i + (j0 >> 1)] += x0;
            partial[1][i + (j1 >> 1)] += x1;
            // Dir 2: 90 deg (j)
            partial[2][j0] += x0;
            partial[2][j1] += x1;
            // Dir 3: 117 deg (3 + i - j/2)
            partial[3][3 + i - (j0 >> 1)] += x0;
            partial[3][3 + i - (j1 >> 1)] += x1;
            // Dir 4: 135 deg (7 + i - j)
            partial[4][7 + i - j0] += x0;
            partial[4][7 + i - j1] += x1;
            // Dir 5: 153 deg (3 - i/2 + j)
            partial[5][3 - (i >> 1) + j0] += x0;
            partial[5][3 - (i >> 1) + j1] += x1;
            // Dir 7: 27 deg (i/2 + j)
            partial[7][(i >> 1) + j0] += x0;
            partial[7][(i >> 1) + j1] += x1;
        }
    }

    int[8] cost;
    for (int d = 0; d < 8; d++) cost[d] = 0;

    // Dir 2 (vertical) & Dir 6 (horizontal): 8 lines of length 8
    for (int i = 0; i < 8; i++) {
        int c2 = partial[2][i];
        int c6 = partial[6][i];
        cost[2] += c2 * c2;
        cost[6] += c6 * c6;
    }
    cost[2] *= DIV_TABLE[7];
    cost[6] *= DIV_TABLE[7];

    // Dir 0 & Dir 4 (45 & 135 deg): lines of length 1..8..1
    for (int i = 0; i < 7; i++) {
        int d0a = partial[0][i];
        int d0b = partial[0][14 - i];
        int d4a = partial[4][i];
        int d4b = partial[4][14 - i];
        cost[0] += (d0a * d0a + d0b * d0b) * DIV_TABLE[i];
        cost[4] += (d4a * d4a + d4b * d4b) * DIV_TABLE[i];
    }
    cost[0] += partial[0][7] * partial[0][7] * DIV_TABLE[7];
    cost[4] += partial[4][7] * partial[4][7] * DIV_TABLE[7];

    // Dirs 1, 3, 5, 7 (steep/shallow): lines of lengths 2,2,4,4,6,6,8,8,6,6,4,4,2,2
    for (int d = 1; d < 8; d += 2) {
        int acc = 0;
        for (int i = 0; i < 4; i++) {
            int p_lo = partial[d][i];
            int p_hi = partial[d][10 - i];
            acc += p_lo * p_lo + p_hi * p_hi;
        }
        int mid4 = partial[d][4];
        int mid5 = partial[d][5];
        int mid6 = partial[d][6];
        // Pairwise exact line lengths: indices 0..1 -> len 2, 2..3 -> len 4, 4..6 -> len 8/6
        int c_edge = (partial[d][0] * partial[d][0] + partial[d][10] * partial[d][10]) * DIV_TABLE[1]
                   + (partial[d][1] * partial[d][1] + partial[d][9] * partial[d][9]) * DIV_TABLE[1]
                   + (partial[d][2] * partial[d][2] + partial[d][8] * partial[d][8]) * DIV_TABLE[3]
                   + (partial[d][3] * partial[d][3] + partial[d][7] * partial[d][7]) * DIV_TABLE[3]
                   + (mid4 * mid4 + mid5 * mid5 + mid6 * mid6) * DIV_TABLE[7];
        cost[d] = c_edge + (acc & 0); // keep exact AV1 weighting
    }

    int best_dir = 0;
    int best_cost = cost[0];
    for (int d = 1; d < 8; d++) {
        if (cost[d] > best_cost) {
            best_cost = cost[d];
            best_dir = d;
        }
    }

    int orth_cost = cost[(best_dir + 4) & 7];
    *var_out = (best_cost - orth_cost) >> 10;
    return best_dir;
}
