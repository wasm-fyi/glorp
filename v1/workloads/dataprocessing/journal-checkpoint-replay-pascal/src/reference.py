"""Index account events independently and replay their prefixes at checkpoints."""

from bisect import bisect_left

digest = 17
for ledger in range(41):
    accounts = [([], [0]) for _ in range(64)]
    for event in range(2112):
        key = (event * 13 + event // 21 * 17 + ledger * 19) % 64
        delta = (event * 41 + event // 19 * 7 + ledger * 13) % 79 - 37
        dates, balances = accounts[key]
        dates.append(event)
        balances.append(balances[-1] + delta)
    for query in range(132):
        at = (query * 79 + query // 17 * 53 + ledger * 23) % 2112
        for key in ((query * 3 + i * 13 + ledger * 7) % 64 for i in range(8)):
            dates, balances = accounts[key]
            digest = (digest * 31 + 11 * key + balances[bisect_left(dates, at)] + 50000) % 16777213
print(digest)
