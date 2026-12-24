int even_parity(int b) {
    int p = 0;
    int i;
    for (i = 0; i < 8; i = i + 1) {
        p = p ^ ((b >> i) & 1);
    }
    return p;
}

extern int benchmark() {
    int *tx_fifo = (int *)1024;
    int *rx_fifo = (int *)1280;
    int tx_head = 0;
    int tx_tail = 0;
    int tx_cnt = 0;
    int rx_head = 0;
    int rx_tail = 0;
    int rx_cnt = 0;

    int tx_busy = 0;
    int tx_shift = 0;
    int tx_bits = 0;

    int rx_active = 0;
    int rx_shift = 0;
    int rx_bits = 0;
    int line = 1;

    int parity_err = 0;
    int frame_err = 0;
    int rx_total = 0;
    int acc = 0;
    int tick;

    for (tick = 0; tick < 1600; tick = tick + 1) {
        if ((tick & 7) == 0 && tx_cnt < 16) {
            int payload = ((tick * 13 + 29) & 255);
            tx_fifo[tx_tail] = payload;
            tx_tail = (tx_tail + 1) & 15;
            tx_cnt = tx_cnt + 1;
        }

        if (tx_busy == 0 && tx_cnt > 0) {
            int b = tx_fifo[tx_head];
            tx_head = (tx_head + 1) & 15;
            tx_cnt = tx_cnt - 1;
            int par = even_parity(b);
            tx_shift = (1 << 10) | (par << 9) | (b << 1) | 0;
            tx_bits = 11;
            tx_busy = 1;
        }

        if (tx_busy != 0) {
            line = tx_shift & 1;
            tx_shift = tx_shift >> 1;
            tx_bits = tx_bits - 1;
            if (tx_bits == 0) {
                tx_busy = 0;
            }
        } else {
            line = 1;
        }

        int rx_line = line;
        if ((tick % 137) == 53) {
            rx_line = rx_line ^ 1;
        }

        if (rx_active == 0) {
            if (rx_line == 0) {
                rx_active = 1;
                rx_bits = 0;
                rx_shift = 0;
            }
        } else {
            rx_shift = rx_shift | (rx_line << rx_bits);
            rx_bits = rx_bits + 1;
            if (rx_bits == 10) {
                int data = rx_shift & 255;
                int par = (rx_shift >> 8) & 1;
                int stop = (rx_shift >> 9) & 1;
                if (stop == 0) {
                    frame_err = frame_err + 1;
                }
                if (par != even_parity(data)) {
                    parity_err = parity_err + 1;
                } else if (rx_cnt < 16) {
                    rx_fifo[rx_tail] = data;
                    rx_tail = (rx_tail + 1) & 15;
                    rx_cnt = rx_cnt + 1;
                }
                rx_active = 0;
            }
        }

        if (rx_cnt > 0 && ((tick & 3) == 1)) {
            int out_b = rx_fifo[rx_head];
            rx_head = (rx_head + 1) & 15;
            rx_cnt = rx_cnt - 1;
            rx_total = rx_total + 1;
            acc = (acc * 31 + out_b) & 2147483647;
        }
    }

    return acc ^ (rx_total * 97) ^ (parity_err * 13) ^ (frame_err * 7);
}
