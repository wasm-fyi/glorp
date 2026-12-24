def benchmark() -> int:
    # Reuse a 256-byte buffer across 12 INI sections with comments and key=value pairs
    buf: list[int] = [0] * 256
    sec_hash: int = 0
    sections: int = 0
    pairs: int = 0
    digest: int = 0
    sec: int = 0
    while sec < 12:
        pos: int = 0
        # Comment line: "; c" + LF
        buf[pos] = 59
        buf[pos + 1] = 32
        buf[pos + 2] = 99
        buf[pos + 3] = 10
        pos += 4
        # Section header: "[sX]" + LF
        buf[pos] = 91
        buf[pos + 1] = 115
        buf[pos + 2] = 65 + sec
        buf[pos + 3] = 93
        buf[pos + 4] = 10
        pos += 5
        kv: int = 0
        while kv < 5:
            # " kX = vY #x" + LF
            buf[pos] = 32
            buf[pos + 1] = 107
            buf[pos + 2] = 48 + kv
            buf[pos + 3] = 32
            buf[pos + 4] = 61
            buf[pos + 5] = 32
            buf[pos + 6] = 118
            buf[pos + 7] = 48 + ((sec + kv) % 10)
            buf[pos + 8] = 32
            buf[pos + 9] = 35
            buf[pos + 10] = 120
            buf[pos + 11] = 10
            pos += 12
            kv += 1
        i: int = 0
        while i < pos:
            while i < pos and buf[i] == 32:
                i += 1
            if i >= pos:
                break
            ch: int = buf[i]
            if ch == 10:
                i += 1
                continue
            if ch == 59 or ch == 35:
                while i < pos and buf[i] != 10:
                    i += 1
                i += 1
                continue
            if ch == 91:
                i += 1
                sh: int = 1
                while i < pos and buf[i] != 93 and buf[i] != 10:
                    sh = (sh * 31 + buf[i]) % 16777213
                    i += 1
                sec_hash = sh
                sections += 1
                while i < pos and buf[i] != 10:
                    i += 1
                i += 1
                continue
            kh: int = 1
            while i < pos and buf[i] != 61 and buf[i] != 10:
                if buf[i] != 32:
                    kh = (kh * 17 + buf[i]) % 16777213
                i += 1
            if i < pos and buf[i] == 61:
                i += 1
                vh: int = 1
                while i < pos and buf[i] != 10 and buf[i] != 35 and buf[i] != 59:
                    if buf[i] != 32:
                        vh = (vh * 23 + buf[i]) % 16777213
                    i += 1
                pairs += 1
                digest = (digest * 13 + sec_hash + kh + vh) % 16777213
            while i < pos and buf[i] != 10:
                i += 1
            i += 1
        sec += 1
    return (digest + sections * 101 + pairs * 37) % 16777213
