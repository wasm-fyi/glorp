def even_parity(byte_val: int) -> int:
    x: int = byte_val & 255
    x = x ^ (x >> 4)
    x = x ^ (x >> 2)
    x = x ^ (x >> 1)
    return x & 1


def benchmark() -> int:
    # 16-byte TX and RX hardware FIFOs
    tx_fifo: list[int] = [0] * 16
    rx_fifo: list[int] = [0] * 16
    tx_head: int = 0
    tx_tail: int = 0
    tx_cnt: int = 0
    rx_head: int = 0
    rx_tail: int = 0
    rx_cnt: int = 0

    # TX state: 0=IDLE, 1..8=DATA, 9=PARITY, 10=STOP
    tx_state: int = 0
    tx_shift: int = 0
    tx_par: int = 0

    # RX state: 0=IDLE, 1..8=DATA, 9=PARITY, 10=STOP
    rx_state: int = 0
    rx_shift: int = 0
    rx_par_err: int = 0
    rx_frame_err: int = 0
    rx_bytes: int = 0
    checksum: int = 0

    rng: int = 551123
    src_left: int = 240
    tick: int = 0
    while tick < 3200:
        # Enqueue synthetic bytes into TX FIFO when space available
        if src_left > 0 and tx_cnt < 16 and (tick & 3) == 0:
            rng = (rng * 1597 + 51749) & 1048575
            b: int = (rng >> 10) & 255
            tx_fifo[tx_tail] = b
            tx_tail = (tx_tail + 1) & 15
            tx_cnt = tx_cnt + 1
            src_left = src_left - 1

        # TX baud-tick transmitter produces wire_bit
        wire_bit: int = 1
        if tx_state == 0:
            if tx_cnt > 0:
                tx_shift = tx_fifo[tx_head]
                tx_head = (tx_head + 1) & 15
                tx_cnt = tx_cnt - 1
                tx_par = even_parity(tx_shift)
                wire_bit = 0  # Start bit
                tx_state = 1
        elif tx_state <= 8:
            wire_bit = tx_shift & 1
            tx_shift = tx_shift >> 1
            tx_state = tx_state + 1
        elif tx_state == 9:
            wire_bit = tx_par
            tx_state = 10
        else:
            wire_bit = 1  # Stop bit
            tx_state = 0

        # Inject deterministic single-bit line noise every 337 ticks
        if (tick % 337) == 19:
            wire_bit = wire_bit ^ 1

        # RX baud-tick receiver
        if rx_state == 0:
            if wire_bit == 0:
                rx_shift = 0
                rx_state = 1
        elif rx_state <= 8:
            rx_shift = rx_shift | (wire_bit << (rx_state - 1))
            rx_state = rx_state + 1
        elif rx_state == 9:
            if even_parity(rx_shift) != wire_bit:
                rx_par_err = rx_par_err + 1
            rx_state = 10
        else:
            if wire_bit != 1:
                rx_frame_err = rx_frame_err + 1
            elif rx_cnt < 16:
                rx_fifo[rx_tail] = rx_shift
                rx_tail = (rx_tail + 1) & 15
                rx_cnt = rx_cnt + 1
            rx_state = 0

        # Drain RX FIFO
        if rx_cnt > 0 and (tick & 7) == 5:
            out_b: int = rx_fifo[rx_head]
            rx_head = (rx_head + 1) & 15
            rx_cnt = rx_cnt - 1
            rx_bytes = rx_bytes + 1
            checksum = (checksum * 31 + out_b) % 16777213

        tick = tick + 1

    return (checksum + rx_bytes * 97 + rx_par_err * 311 + rx_frame_err * 521) % 16777213
