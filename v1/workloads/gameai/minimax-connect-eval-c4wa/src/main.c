int check_win(int *b, int player) {
    int r;
    int c;
    for (r = 0; r < 6; r = r + 1) {
        for (c = 0; c < 4; c = c + 1) {
            int i = r * 7 + c;
            if (b[i] == player && b[i + 1] == player && b[i + 2] == player && b[i + 3] == player) {
                return 1;
            }
        }
    }
    for (r = 0; r < 3; r = r + 1) {
        for (c = 0; c < 7; c = c + 1) {
            int i = r * 7 + c;
            if (b[i] == player && b[i + 7] == player && b[i + 14] == player && b[i + 21] == player) {
                return 1;
            }
        }
    }
    for (r = 0; r < 3; r = r + 1) {
        for (c = 0; c < 4; c = c + 1) {
            int i = r * 7 + c;
            if (b[i] == player && b[i + 8] == player && b[i + 16] == player && b[i + 24] == player) {
                return 1;
            }
            int j = r * 7 + (c + 3);
            if (b[j] == player && b[j + 6] == player && b[j + 12] == player && b[j + 18] == player) {
                return 1;
            }
        }
    }
    return 0;
}

int eval_board(int *b) {
    int score = 0;
    int r;
    int c;
    for (r = 0; r < 6; r = r + 1) {
        for (c = 0; c < 7; c = c + 1) {
            int w = 4 - (c - 3 >= 0 ? c - 3 : 3 - c);
            int cell = b[r * 7 + c];
            if (cell == 1) {
                score = score + w * 3;
            } else if (cell == 2) {
                score = score - w * 3;
            }
        }
    }
    return score;
}

int alphabeta(int *b, int *h, int depth, int alpha, int beta, int player) {
    if (check_win(b, 1) != 0) {
        return 1000 + depth;
    }
    if (check_win(b, 2) != 0) {
        return -1000 - depth;
    }
    if (depth == 0) {
        return eval_board(b);
    }

    int c;
    if (player == 1) {
        int best = -10000;
        for (c = 0; c < 7; c = c + 1) {
            if (h[c] < 6) {
                int r = h[c];
                b[r * 7 + c] = 1;
                h[c] = r + 1;
                int v = alphabeta(b, h, depth - 1, alpha, beta, 2);
                h[c] = r;
                b[r * 7 + c] = 0;
                if (v > best) { best = v; }
                if (best > alpha) { alpha = best; }
                if (alpha >= beta) { break; }
            }
        }
        return best;
    } else {
        int best = 10000;
        for (c = 0; c < 7; c = c + 1) {
            if (h[c] < 6) {
                int r = h[c];
                b[r * 7 + c] = 2;
                h[c] = r + 1;
                int v = alphabeta(b, h, depth - 1, alpha, beta, 1);
                h[c] = r;
                b[r * 7 + c] = 0;
                if (v < best) { best = v; }
                if (best < beta) { beta = best; }
                if (alpha >= beta) { break; }
            }
        }
        return best;
    }
}

extern int benchmark() {
    int *b = (int *)1024;
    int *h = (int *)1280;
    int i;
    int pos;
    int acc = 0;

    for (pos = 0; pos < 6; pos = pos + 1) {
        for (i = 0; i < 42; i = i + 1) { b[i] = 0; }
        for (i = 0; i < 7; i = i + 1) { h[i] = 0; }

        int m;
        for (m = 0; m < 8; m = m + 1) {
            int col = (pos * 3 + m * 5 + 2) % 7;
            if (h[col] < 6) {
                b[h[col] * 7 + col] = (m & 1) + 1;
                h[col] = h[col] + 1;
            }
        }

        int sc = alphabeta(b, h, 3, -10000, 10000, 1);
        acc = (acc * 31 + sc + 2048) & 2147483647;
    }
    return acc;
}
