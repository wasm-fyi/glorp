A_ENT: list[int] = [0] * 64
A_HP: list[int] = [0] * 64
B_ENT: list[int] = [0] * 64
B_HP: list[int] = [0] * 64
B_DMG: list[int] = [0] * 64
LOC_TBL: list[int] = [0] * 64
LOC_ROW: list[int] = [0] * 64


def benchmark() -> int:
    # Two archetype tables (A: idle, B: active) with swap-remove compaction on entity migration
    cap: int = 64
    a_ent: list[int] = A_ENT
    a_hp: list[int] = A_HP
    b_ent: list[int] = B_ENT
    b_hp: list[int] = B_HP
    b_dmg: list[int] = B_DMG
    loc_tbl: list[int] = LOC_TBL
    loc_row: list[int] = LOC_ROW
    checksum: int = 0
    sim: int = 0
    while sim < 64:
        a_cnt: int = cap
        b_cnt: int = 0
        i: int = 0
        while i < cap:
            a_ent[i] = i
            a_hp[i] = 100 + ((i * 17 + sim * 7) & 63)
            loc_tbl[i] = 0
            loc_row[i] = i
            i = i + 1
        seed: int = 7507 + sim * 3889
        op: int = 0
        while op < 192:
            seed = ((seed & 0xFFFFF) * 1665 + 10139) & 0xFFFFF
            ent: int = (seed >> 8) & 63
            tbl: int = loc_tbl[ent]
            row: int = loc_row[ent]
            if tbl == 0:
                # Move entity from A -> B with swap-remove compaction in A
                hp: int = a_hp[row]
                last: int = a_cnt - 1
                if row != last:
                    moved_e: int = a_ent[last]
                    a_ent[row] = moved_e
                    a_hp[row] = a_hp[last]
                    loc_row[moved_e] = row
                a_cnt = last
                b_ent[b_cnt] = ent
                b_hp[b_cnt] = hp + 10
                b_dmg[b_cnt] = 5 + ((seed >> 8) & 15)
                loc_tbl[ent] = 1
                loc_row[ent] = b_cnt
                b_cnt = b_cnt + 1
            else:
                # Move entity from B -> A with swap-remove compaction in B
                hp = b_hp[row] - b_dmg[row]
                if hp < 1:
                    hp = 1
                last = b_cnt - 1
                if row != last:
                    moved_e = b_ent[last]
                    b_ent[row] = moved_e
                    b_hp[row] = b_hp[last]
                    b_dmg[row] = b_dmg[last]
                    loc_row[moved_e] = row
                b_cnt = last
                a_ent[a_cnt] = ent
                a_hp[a_cnt] = hp
                loc_tbl[ent] = 0
                loc_row[ent] = a_cnt
                a_cnt = a_cnt + 1
            op = op + 1
        i = 0
        while i < b_cnt:
            checksum = (checksum * 23 + b_ent[i] * 7 + b_hp[i] + b_dmg[i]) % 16777213
            i = i + 1
        checksum = (checksum * 31 + a_cnt * 13 + b_cnt) % 16777213
        sim = sim + 1
    return checksum & 0x7FFFFFFF
