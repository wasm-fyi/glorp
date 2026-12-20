"""Integer 5/3 lifting using complete one-dimensional row and column views."""

def analysis(values):
    even, odd = values[::2],values[1::2]
    upcoming = even[1:]+even[-1:]
    differences = [odd-(left+right)//2 for odd,left,right in zip(odd,even,upcoming)]
    preceding = differences[:1]+differences[:-1]
    coarse = [x+(a+b+2)//4 for x,a,b in zip(even,differences,preceding)]
    return coarse+differences

def synthesize(values):
    half = len(values)//2
    high = values[half:]
    previous = high[:1]+high[:-1]
    even = [x-(a+b+2)//4 for x,a,b in zip(values[:half],high,previous)]
    following = even[1:]+even[-1:]
    odd = [value+(a+b)//2 for value,a,b in zip(high,even,following)]
    return [item for pair in zip(even,odd) for item in pair]

checksum = 17
for image in range(37):
    field = [[(13*(y//6)+11*(x//13)+x*y//19+17*image)%211
              +(31*y+53*x+97*image)%33-16 for x in range(64)] for y in range(48)]
    bitmap = [row[:] for row in field]
    for height,width in ((48,64),(24,32)):
        for row in bitmap[:height]:
            row[:width] = analysis(row[:width])
        for col in range(width):
            coefficients = analysis([row[col] for row in bitmap[:height]])
            for row,value in zip(bitmap,coefficients):
                row[col] = value
    threshold = 5+image%11
    for y,row in enumerate(bitmap):
        for x,coef in enumerate(row):
            if x >= 16 or y >= 12:
                polarity = -1 if coef < 0 else 1
                row[x] = polarity * max(0,abs(coef)-threshold)
    for height,width in ((24,32),(48,64)):
        for col in range(width):
            values = synthesize([row[col] for row in bitmap[:height]])
            for row,value in zip(bitmap,values):
                row[col] = value
        for row in bitmap[:height]:
            row[:width] = synthesize(row[:width])
    for original,reconstructed in zip(field,bitmap):
        for source,target in zip(original,reconstructed):
            checksum = (31*checksum+256+target+7*abs(target-source))%16777213
print(checksum)
