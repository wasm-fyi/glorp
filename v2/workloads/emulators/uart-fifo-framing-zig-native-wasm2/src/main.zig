const FIFO_CAP: usize = 16;
const MSG_LEN: usize = 256;

var tx_fifo: [FIFO_CAP]u8 = undefined;
var rx_fifo: [FIFO_CAP]u8 = undefined;
var tx_msg: [MSG_LEN]u8 = undefined;
var rx_msg: [MSG_LEN]u8 = undefined;

fn evenParity(b: u8) u1 {
    var x = b;
    x ^= x >> 4;
    x ^= x >> 2;
    x ^= x >> 1;
    return @intCast(x & 1);
}

export fn benchmark() u32 {
    var s: u32 = 0x31415926;
    for (0..MSG_LEN) |i| {
        s = s *% 1664525 +% 1013904223;
        tx_msg[i] = @intCast((s >> 16) & 0xff);
        rx_msg[i] = 0;
    }
    for (0..FIFO_CAP) |i| {
        tx_fifo[i] = 0;
        rx_fifo[i] = 0;
    }

    var tx_head: usize = 0;
    var tx_tail: usize = 0;
    var tx_cnt: usize = 0;
    var rx_head: usize = 0;
    var rx_tail: usize = 0;
    var rx_cnt: usize = 0;

    var sent_idx: usize = 0;
    var recv_idx: usize = 0;

    // 11-bit frame: start(0) + 8 data bits + even parity + stop(1)
    var tx_active: bool = false;
    var tx_shift: u16 = 0;
    var tx_bits_left: u8 = 0;

    var rx_active: bool = false;
    var rx_shift: u16 = 0;
    var rx_bit_idx: u8 = 0;

    var parity_errs: u32 = 0;
    var frame_errs: u32 = 0;
    var line: u1 = 1;

    for (0..4096) |tick| {
        // Feed TX FIFO from message buffer.
        while (tx_cnt < FIFO_CAP and sent_idx < MSG_LEN) {
            tx_fifo[tx_tail] = tx_msg[sent_idx];
            tx_tail = (tx_tail + 1) & (FIFO_CAP - 1);
            tx_cnt += 1;
            sent_idx += 1;
        }

        // TX baud tick.
        if (!tx_active) {
            if (tx_cnt > 0) {
                const byte = tx_fifo[tx_head];
                tx_head = (tx_head + 1) & (FIFO_CAP - 1);
                tx_cnt -= 1;
                const p: u16 = evenParity(byte);
                tx_shift = (@as(u16, 1) << 10) | (p << 9) | (@as(u16, byte) << 1);
                tx_bits_left = 11;
                tx_active = true;
            }
            line = 1;
        }
        if (tx_active) {
            line = @intCast(tx_shift & 1);
            tx_shift >>= 1;
            tx_bits_left -= 1;
            if (tx_bits_left == 0) tx_active = false;
        }

        // Inject occasional deterministic line noise on parity bit.
        const rx_line: u1 = if ((tick & 511) == 255) line ^ 1 else line;

        // RX baud tick.
        if (!rx_active) {
            if (rx_line == 0) {
                rx_active = true;
                rx_shift = 0;
                rx_bit_idx = 0;
            }
        } else {
            rx_shift |= @as(u16, rx_line) << @as(u4, @intCast(rx_bit_idx));
            rx_bit_idx += 1;
            if (rx_bit_idx == 10) {
                rx_active = false;
                const byte: u8 = @intCast(rx_shift & 0xff);
                const par: u1 = @intCast((rx_shift >> 8) & 1);
                const stop: u1 = @intCast((rx_shift >> 9) & 1);
                if (par != evenParity(byte)) parity_errs +%= 1;
                if (stop != 1) frame_errs +%= 1;
                if (rx_cnt < FIFO_CAP) {
                    rx_fifo[rx_tail] = byte;
                    rx_tail = (rx_tail + 1) & (FIFO_CAP - 1);
                    rx_cnt += 1;
                }
            }
        }

        // Drain RX FIFO into received message buffer.
        while (rx_cnt > 0 and recv_idx < MSG_LEN) {
            rx_msg[recv_idx] = rx_fifo[rx_head];
            rx_head = (rx_head + 1) & (FIFO_CAP - 1);
            rx_cnt -= 1;
            recv_idx += 1;
        }
    }

    var verify_buf: [MSG_LEN]u8 = undefined;
    @memcpy(verify_buf[0..MSG_LEN], rx_msg[0..MSG_LEN]);
    var h: u32 = (parity_errs *% 131) ^ (frame_errs *% 17) ^ @as(u32, @intCast(recv_idx));
    for (0..MSG_LEN) |i| {
        h = (h *% 16777619) ^ verify_buf[i];
    }
    return h;
}
