def add_state(op: list[int], a: list[int], b: list[int], states: list[int], visited: list[int], gen: int, s: int, cnt: int) -> int:
    if visited[s] == gen:
        return cnt
    visited[s] = gen
    if op[s] == 3:  # SPLIT -> a, b
        cnt = add_state(op, a, b, states, visited, gen, a[s], cnt)
        cnt = add_state(op, a, b, states, visited, gen, b[s], cnt)
        return cnt
    if op[s] == 2:  # JMP -> a
        return add_state(op, a, b, states, visited, gen, a[s], cnt)
    states[cnt] = s
    return cnt + 1


def nfa_match(op: list[int], a: list[int], b: list[int], text: list[int], tlen: int, cur: list[int], nxt: list[int], vis: list[int]) -> int:
    # Ops: 1=CHAR(a=ch), 2=JMP(a=target), 3=SPLIT(a=t1,b=t2), 4=MATCH
    gen: int = 1
    c_cnt: int = add_state(op, a, b, cur, vis, gen, 0, 0)
    i: int = 0
    while i < tlen and c_cnt > 0:
        ch: int = text[i]
        gen = gen + 1
        n_cnt: int = 0
        k: int = 0
        while k < c_cnt:
            s: int = cur[k]
            if op[s] == 1 and (a[s] == ch or a[s] == 46):
                n_cnt = add_state(op, a, b, nxt, vis, gen, s + 1, n_cnt)
            k = k + 1
        k = 0
        while k < n_cnt:
            cur[k] = nxt[k]
            k = k + 1
        c_cnt = n_cnt
        i = i + 1
    k = 0
    while k < c_cnt:
        if op[cur[k]] == 4:
            return 1
        k = k + 1
    return 0


def benchmark() -> int:
    # Regex: (a|b)*abb(a|c)*  encoded as Thompson NFA bytecode
    # 0: SPLIT(1, 5)     # (a|b)*
    # 1: SPLIT(2, 4)     # a|b
    # 2: CHAR('a')
    # 3: JMP(0)
    # 4: CHAR('b') -> next is 5? Wait: put JMP(0) at 5!
    op: list[int] = [3, 3, 1, 2, 1, 2, 1, 1, 1, 3, 3, 1, 2, 1, 2, 4]
    a: list[int] =  [1, 2, 97, 0, 98, 0, 97, 98, 98, 10, 11, 97, 9, 99, 9, 0]
    b: list[int] =  [6, 4, 0, 0, 0, 0, 0, 0, 0, 15, 13, 0, 0, 0, 0, 0]

    cur: list[int] = [0] * 16
    nxt: list[int] = [0] * 16
    vis: list[int] = [0] * 16
    text: list[int] = [0] * 32

    seed: int = 51787
    matches: int = 0
    checksum: int = 0
    trial: int = 0
    while trial < 160:
        tlen: int = 12 + (trial & 15)
        i: int = 0
        while i < tlen:
            seed = (seed * 1399 + 14821) & 0x7FFF
            r: int = seed & 3
            if r < 2:
                text[i] = 97  # 'a'
            elif r == 2:
                text[i] = 98  # 'b'
            else:
                text[i] = 99  # 'c'
            i = i + 1
        # Occasionally plant "abb" to exercise match paths
        if (trial & 3) == 0:
            mid: int = tlen >> 1
            text[mid] = 97
            text[mid + 1] = 98
            text[mid + 2] = 98

        j: int = 0
        while j < 16:
            vis[j] = 0
            j = j + 1
        m: int = nfa_match(op, a, b, text, tlen, cur, nxt, vis)
        matches = matches + m
        checksum = (checksum * 31 + m * 17 + tlen) % 16777213
        trial = trial + 1

    return (checksum + matches * 101) % 16777213
