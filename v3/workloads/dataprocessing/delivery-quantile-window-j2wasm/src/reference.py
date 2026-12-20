"""Check rolling delivery percentiles by sorting every observed window."""

from collections import deque

result = 17
for route in range(31):
    window = deque(maxlen=91)
    for delivery in range(2700):
        value = (7 * route + delivery // 19 * 13 + 31 * delivery) % 83
        window.append(value + (87 if delivery % 37 < 9 else 0))
        if len(window) == 91 and delivery % 11 == 0:
            ordered = sorted(window)
            result = (result * 31 + 19 * ordered[81] + 3 * ordered[45]) % 16777213
print(result)
