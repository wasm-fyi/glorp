def insert_sorted(keys: list[int], base: int, cnt: int, key: int) -> int:
    i: int = cnt - 1
    while i >= 0 and keys[base + i] > key:
        keys[base + i + 1] = keys[base + i]
        i = i - 1
    keys[base + i + 1] = key
    return cnt + 1


KEYS: list[int] = [0] * 384
CNT: list[int] = [0] * 24
NXT: list[int] = [0] * 24


def benchmark() -> int:
    max_leaves: int = 24
    cap: int = 16
    keys: list[int] = KEYS
    cnt: list[int] = CNT
    nxt: list[int] = NXT

    seed: int = 17321
    checksum: int = 0
    run: int = 0
    while run < 16:
        i: int = 0
        while i < max_leaves:
            cnt[i] = 0
            nxt[i] = -1
            i = i + 1
        num_leaves: int = 1
        splits: int = 0

        ins: int = 0
        while ins < 180:
            if (ins & 3) == 0:
                key: int = ins * 17 + run
            else:
                seed = (seed * 1451 + 12347) & 0x7FFF
                key = seed
            # Find target leaf along linked leaf chain
            cur: int = 0
            while nxt[cur] != -1:
                nc: int = nxt[cur]
                if cnt[nc] > 0 and key >= keys[nc * cap]:
                    cur = nc
                else:
                    break
            # Split if full and space remains
            if cnt[cur] == cap and num_leaves < max_leaves:
                new_leaf: int = num_leaves
                num_leaves = num_leaves + 1
                mid: int = cap >> 1
                k: int = mid
                while k < cap:
                    keys[new_leaf * cap + (k - mid)] = keys[cur * cap + k]
                    k = k + 1
                cnt[new_leaf] = cap - mid
                cnt[cur] = mid
                nxt[new_leaf] = nxt[cur]
                nxt[cur] = new_leaf
                splits = splits + 1
                if key >= keys[new_leaf * cap]:
                    cur = new_leaf
            if cnt[cur] < cap:
                cnt[cur] = insert_sorted(keys, cur * cap, cnt[cur], key)
            ins = ins + 1

        # Traverse leaf chain and hash keys
        cur = 0
        while cur != -1:
            j: int = 0
            while j < cnt[cur]:
                checksum = (checksum * 29 + keys[cur * cap + j]) % 16777213
                j = j + 1
            cur = nxt[cur]
        checksum = (checksum + splits * 13) % 16777213
        run = run + 1

    return checksum
