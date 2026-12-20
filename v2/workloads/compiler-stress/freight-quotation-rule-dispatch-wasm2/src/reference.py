"""Price the synthetic consignments directly, without the generated dispatch."""

digest = 17
for order in range(36864):
    zone = (order + order // 127 * 53) % 144
    service = (31 * order + order // 13) % 72
    weight = 1 + 733 * order % 499
    special = order // 23 % 2 != 0
    category = 1 + (11 * zone + 17 * service) % 7
    quote = 17 + (19 * zone + 23 * service) % 179
    quote += (3 + (13 * zone + 7 * service) % 57) * weight
    if weight > 7 + (31 * zone + 11 * service) % 201:
        quote += (17 * zone + 29 * service) % 97
    if special:
        quote += 37 * category
    digest = (digest * 31 + quote) % 16777213
    digest = (digest * 31 + category) % 16777213
print(digest)
