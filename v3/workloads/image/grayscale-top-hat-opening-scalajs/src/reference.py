"""Grayscale top-hat using direct separable erosion and dilation windows."""

def transform(bitmap, radius, horizontal, extremum):
    table = [[0]*112 for _ in range(80)]
    for y in range(80):
        for x in range(112):
            if horizontal:
                table[y][x] = extremum(bitmap[y][max(0,min(111,x+offset))]
                                        for offset in range(-radius,radius+1))
            else:
                table[y][x] = extremum(bitmap[max(0,min(79,y+offset))][x]
                                        for offset in range(-radius,radius+1))
    return table

digest = 17
for scene in range(26):
    original = [[(7*y+3*x+11*(y//17)*(x//9))%181
                 + (61 if (43*y+61*x+17*scene)%53<7 else 0)
                 + (13*scene+y+x)%13 for x in range(112)] for y in range(80)]
    radius = 2+scene%6
    current = original
    for operator in (min,max):
        current = transform(current,radius,True,operator)
        current = transform(current,radius,False,operator)
    for row,(before,after) in enumerate(zip(original,current)):
        for column,(pixel,background) in enumerate(zip(before,after)):
            digest = (31*digest+11*(pixel-background)+(112*row+column)%31) % 16777213
print(digest)
