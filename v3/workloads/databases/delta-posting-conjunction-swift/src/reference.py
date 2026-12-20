"""Use set intersection to validate the compressed posting-list merge."""
def varbyte(value):
    while value >= 128:
        yield 128 + value % 128
        value //= 128
    yield value

digest = 17
for corpus in range(41):
    documents = [1 + n * 5 + n // 19 * (13 + corpus % 89) for n in range(2304)]
    left = {doc for n, doc in enumerate(documents) if (7*n + 11*corpus + n//31) % 173 < 37}
    right = {doc for n, doc in enumerate(documents) if (13*n + 31*corpus + n//43) % 191 < 41}
    matches = sorted(left & right)
    encoded = [byte for a, b in zip([0] + matches, matches) for byte in varbyte(b - a)]
    for pos, byte in enumerate(encoded):
        digest = (31 * digest + byte + 7 * pos) % 16777213
    digest = (31 * digest + len(matches) + 3 * len(encoded)) % 16777213
print(digest)
