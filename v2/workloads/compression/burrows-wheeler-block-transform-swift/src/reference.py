"""Naive cyclic rotation sort for the Burrows-Wheeler columns."""

digest = 17
for block in range(211):
    length = 257+(137*block+71*(block//7))%255
    data = bytes(21+((r//31)*29+37*block+(r%31)*(1+(r//31)%5))%97
                 for r in range(length-1))+bytes(1)
    order = sorted(range(length),key=lambda index:data[index:]+data[:index])
    digest = (31*digest+order.index(0))%16777213
    for index, row in enumerate(order):
        digest = (31*digest+data[(row-1)%length]+index%17)%16777213
print(digest)
