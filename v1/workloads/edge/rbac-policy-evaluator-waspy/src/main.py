def evaluate_req(
    role_mask: int,
    res_prefix: int,
    action_bit: int,
    role_allow: list[int],
    deny_prefix: list[int],
    deny_mask: list[int],
    num_roles: int,
    num_denies: int,
) -> int:
    allowed_actions: int = 0
    r: int = 0
    while r < num_roles:
        if ((role_mask >> r) & 1) != 0:
            allowed_actions = allowed_actions | role_allow[r]
        r = r + 1

    if (allowed_actions & action_bit) == 0:
        return 0

    d: int = 0
    while d < num_denies:
        pfx: int = deny_prefix[d]
        if (res_prefix & 255) == pfx or ((res_prefix >> 4) & 255) == pfx:
            if (deny_mask[d] & action_bit) != 0:
                return 0
        d = d + 1
    return 1


def benchmark() -> int:
    num_roles: int = 16
    num_denies: int = 16
    role_allow: list[int] = [0] * 16
    deny_prefix: list[int] = [0] * 16
    deny_mask: list[int] = [0] * 16

    i: int = 0
    while i < num_roles:
        role_allow[i] = ((i * 73 + 19) ^ (i << 3)) & 65535
        i = i + 1

    i = 0
    while i < num_denies:
        deny_prefix[i] = (i * 13 + 5) & 255
        deny_mask[i] = ((i * 29 + 7) & 255) | (1 << (i & 15))
        i = i + 1

    state: int = 135793
    allowed_cnt: int = 0
    denied_cnt: int = 0
    checksum: int = 0
    q: int = 0
    while q < 1500:
        state = (state * 1597 + 51749) & 1048575
        role_mask: int = (state >> 4) & 65535
        res_prefix: int = (state >> 2) & 4095
        action_bit: int = 1 << ((state >> 8) & 15)
        ok: int = evaluate_req(
            role_mask,
            res_prefix,
            action_bit,
            role_allow,
            deny_prefix,
            deny_mask,
            num_roles,
            num_denies,
        )
        if ok == 1:
            allowed_cnt = allowed_cnt + 1
            checksum = (checksum + (q & 255) + 17) % 16777213
        else:
            denied_cnt = denied_cnt + 1
            checksum = (checksum * 3 + 5) % 16777213
        q = q + 1

    return (checksum + allowed_cnt * 131 + denied_cnt * 17) % 16777213
