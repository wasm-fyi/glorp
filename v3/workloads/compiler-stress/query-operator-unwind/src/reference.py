mask = (1 << 32) - 1
checksum = 0
for key in range(32768):
    rejected = key // 8 % 2 and key % 8 == 0
    if rejected or key % 4 == 2:
        value = key + 7 if key & 2 else key ^ 0x155
    elif key % 4 == 0:
        value = key * 3
    else:
        value = key ^ 247
    checksum = (((checksum << 5) | (checksum >> 27)) + value) & mask
print(checksum)
