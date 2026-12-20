"""Reference temporal join using sorted history for each account."""

from collections import defaultdict

checksum = 17
for ledger in range(41):
    history = defaultdict(list)
    for entry in range(1056):
        account = (13*entry + 31*ledger) % 96
        first = (31*(entry // 96) + 11*(entry % 29) + 13*ledger) % 733
        last = first + 20 + (53*entry + 19*ledger) % 247
        written = (7*(entry // 17) + 43*ledger + 13*(entry % 31)) % 721
        value = (331*entry + 131*ledger) % 16303 - 7900
        history[account].append((written, entry, first, last, value))
    for versions in history.values():
        versions.sort(reverse=True)
    for query in range(913):
        current = (37*query + 19*ledger + 3*(query // 19)) % 913
        cutoff = (61*query + 131*ledger) % 721
        portfolio = (23*query + 11*ledger) % 12
        values = []
        for account in range(portfolio, 96, 12):
            for time, _, first, last, value in history[account]:
                if time <= cutoff and first <= current < last:
                    values.append(value)
                    break
        checksum = (31*checksum + sum(values) + 64000 + 131*len(values) + current) % 16777213
print(checksum)
