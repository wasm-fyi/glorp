def compact_page(slot_off: list[int], slot_len: list[int], n_slots: int, page_size: int) -> int:
    # Pack live tuples tightly from the end of the 4096-byte page downward
    cursor: int = page_size
    i: int = 0
    while i < n_slots:
        ln: int = slot_len[i]
        if ln > 0:
            cursor = cursor - ln
            slot_off[i] = cursor
        else:
            slot_off[i] = 0
        i = i + 1
    return cursor


def benchmark() -> int:
    page_size: int = 4096
    max_slots: int = 64
    slot_off: list[int] = [0] * max_slots
    slot_len: list[int] = [0] * max_slots
    slot_tag: list[int] = [0] * max_slots

    seed: int = 44771
    checksum: int = 0
    page: int = 0
    while page < 48:
        i: int = 0
        while i < max_slots:
            slot_off[i] = 0
            slot_len[i] = 0
            slot_tag[i] = 0
            i = i + 1

        n_slots: int = 0
        free_end: int = page_size
        compactions: int = 0

        op: int = 0
        while op < 160:
            seed = (seed * 1511 + 22193) & 0x7FFF
            if (seed & 3) == 0 and n_slots > 0:
                # Delete a tuple
                del_idx: int = (seed >> 2) % n_slots
                if slot_len[del_idx] > 0:
                    slot_len[del_idx] = 0
                    slot_off[del_idx] = 0
            else:
                # Insert a variable-length tuple (24..151 bytes)
                tlen: int = 24 + (seed & 127)
                header_end: int = 16 + (n_slots + 1) * 4
                if free_end - tlen < header_end:
                    free_end = compact_page(slot_off, slot_len, n_slots, page_size)
                    compactions = compactions + 1
                # Reuse tombstoned slot if available
                target: int = -1
                s: int = 0
                while s < n_slots:
                    if slot_len[s] == 0:
                        target = s
                        break
                    s = s + 1
                if target == -1 and n_slots < max_slots:
                    target = n_slots
                    n_slots = n_slots + 1
                header_end2: int = 16 + n_slots * 4
                if target != -1 and free_end - tlen >= header_end2:
                    free_end = free_end - tlen
                    slot_off[target] = free_end
                    slot_len[target] = tlen
                    slot_tag[target] = (seed >> 3) & 255
            op = op + 1

        live_bytes: int = 0
        s = 0
        while s < n_slots:
            if slot_len[s] > 0:
                live_bytes = live_bytes + slot_len[s]
                checksum = (checksum * 29 + slot_off[s] + slot_tag[s]) % 16777213
            s = s + 1
        checksum = (checksum * 17 + live_bytes + compactions * 11) % 16777213
        page = page + 1

    return checksum
