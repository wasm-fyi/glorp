def append_num(buf: list[int], pos: int, num: int) -> int:
    d2: int = (num // 100) % 10
    d1: int = (num // 10) % 10
    d0: int = num % 10
    if d2 > 0:
        buf[pos] = 48 + d2
        pos += 1
    if d2 > 0 or d1 > 0:
        buf[pos] = 48 + d1
        pos += 1
    buf[pos] = 48 + d0
    return pos + 1

def benchmark() -> int:
    # Reuse a 256-byte chunk buffer across 12 batches of 4 RFC-4180 CSV rows
    buf: list[int] = [0] * 256
    fields: int = 0
    rows: int = 0
    num_acc: int = 0
    quoted_chars: int = 0
    batch: int = 0
    while batch < 12:
        pos: int = 0
        r: int = 0
        while r < 4:
            row_id: int = batch * 4 + r
            pos = append_num(buf, pos, row_id * 7 + 13)
            buf[pos] = 44  # comma
            pos += 1
            buf[pos] = 34  # quote
            buf[pos + 1] = 97 + (row_id % 26)
            buf[pos + 2] = 44  # comma inside quotes
            buf[pos + 3] = 34
            buf[pos + 4] = 34  # escaped quote
            buf[pos + 5] = 120
            buf[pos + 6] = 34
            pos += 7
            buf[pos] = 44
            pos += 1
            pos = append_num(buf, pos, (row_id * 31 + 5) % 900)
            buf[pos] = 10  # LF
            pos += 1
            r += 1
        in_quote: int = 0
        cell_val: int = 0
        is_num: int = 1
        i: int = 0
        while i < pos:
            ch: int = buf[i]
            if in_quote == 1:
                if ch == 34:
                    if i + 1 < pos and buf[i + 1] == 34:
                        quoted_chars += 1
                        i += 2
                        continue
                    else:
                        in_quote = 0
                else:
                    quoted_chars += 1
                is_num = 0
            else:
                if ch == 34:
                    in_quote = 1
                    is_num = 0
                elif ch == 44 or ch == 10:
                    fields += 1
                    if is_num == 1:
                        num_acc = (num_acc + cell_val) % 16777213
                    cell_val = 0
                    is_num = 1
                    if ch == 10:
                        rows += 1
                elif ch >= 48 and ch <= 57:
                    cell_val = cell_val * 10 + (ch - 48)
                else:
                    is_num = 0
            i += 1
        batch += 1
    return (num_acc * 17 + fields * 31 + rows * 7 + quoted_chars) % 16777213
