def record_crc(lsn: int, page_id: int, val: int, flags: int) -> int:
    crc: int = 0x5A3C
    crc = ((crc * 33) ^ lsn) & 0xFFFF
    crc = ((crc * 33) ^ page_id) & 0xFFFF
    crc = ((crc * 33) ^ val) & 0xFFFF
    crc = ((crc * 33) ^ flags) & 0xFFFF
    return crc


def benchmark() -> int:
    # WAL frame: 5 ints per record (lsn, page_id, val, flags, crc), 48 records = 240 ints
    wal: list[int] = [0] * 240
    pages: list[int] = [0] * 64
    page_lsn: list[int] = [0] * 64

    seed: int = 29873
    checksum: int = 0
    epoch: int = 0
    while epoch < 40:
        # Append 48 WAL records
        rec: int = 0
        while rec < 48:
            seed = (seed * 1621 + 19457) & 0x7FFF
            lsn: int = epoch * 48 + rec + 1
            pid: int = seed & 63
            val: int = (seed >> 6) + epoch * 7
            flags: int = 1 if (rec % 7) != 0 else 0  # 1 = committed, 0 = uncommitted
            crc: int = record_crc(lsn, pid, val, flags)
            # Inject rare corrupted CRC to test verification
            if (rec == 19) and ((epoch & 3) == 0):
                crc = crc ^ 1
            off: int = rec * 5
            wal[off] = lsn
            wal[off + 1] = pid
            wal[off + 2] = val
            wal[off + 3] = flags
            wal[off + 4] = crc
            rec = rec + 1

        # Replay WAL into buffer pool
        replayed: int = 0
        rec = 0
        while rec < 48:
            off2: int = rec * 5
            lsn2: int = wal[off2]
            pid2: int = wal[off2 + 1]
            val2: int = wal[off2 + 2]
            flags2: int = wal[off2 + 3]
            crc2: int = wal[off2 + 4]
            if crc2 == record_crc(lsn2, pid2, val2, flags2):
                if flags2 == 1 and lsn2 > page_lsn[pid2]:
                    pages[pid2] = (pages[pid2] * 3 + val2) & 0xFFFF
                    page_lsn[pid2] = lsn2
                    replayed = replayed + 1
            rec = rec + 1

        checksum = (checksum * 31 + replayed) % 16777213
        epoch = epoch + 1

    i: int = 0
    while i < 64:
        checksum = (checksum * 17 + pages[i]) % 16777213
        i = i + 1
    return checksum
