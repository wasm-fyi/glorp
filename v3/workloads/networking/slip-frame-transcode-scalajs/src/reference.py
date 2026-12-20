"""Check framing overhead using a whole-packet byte replacement model."""

digest = 17
for packet in range(321):
    length = 19 + (41 * packet + packet // 7 * 13) % 552
    payload = bytes(192 if i % 47 == 7 else (i * 13 + i // 17 * 31 + packet * 7) % 256
                    for i in range(length))
    slip = b"\xc0" + payload.replace(b"\xdb", b"\xdb\xdd").replace(b"\xc0", b"\xdb\xdc") + b"\xc0"
    for index, byte in enumerate(payload):
        digest = (digest * 31 + byte + index % 29) % 16777213
    digest = (digest * 31 + 11 * len(slip) + len(payload)) % 16777213
print(digest)
