"""Sample the even-odd interior at pixel centers and composite luma layers."""

checksum = 17
for asset in range(31):
    raster = [[(3*x + 7*y + 13*asset) % 53 for x in range(96)] for y in range(48)]
    for layer in range(8):
        cx = 38 + (7*asset + 3*layer) % 18
        cy = 18 + (7*asset + 5*layer) % 12
        radius = 10 + (11*asset + 7*layer) % 17
        inset = 4 + (13*asset + 2*layer) % 8
        shoulder = 2 * radius // 3
        offsets = [(-radius,-2),(-inset,-4),(-shoulder,-shoulder),(0,-inset),
                   (shoulder,-shoulder),(inset,-3),(radius,0),(inset,3),
                   (shoulder,shoulder),(0,inset),(-shoulder,shoulder),(-inset,4)]
        points = [(2*(cx+dx), 2*(cy+dy)) for dx,dy in offsets]
        edges = [sorted(pair,key=lambda point:point[1]) for pair in zip(points,points[1:]+points[:1])]
        opacity = 47 + (5*asset + 23*layer) % 128
        foreground = 64 + (13*asset + 31*layer) % 192
        for row, pixels in enumerate(raster):
            ordinate = row * 2 + 1
            spans = [(x0*(y1-y0)+(x1-x0)*(ordinate-y0),y1-y0)
                     for (x0,y0),(x1,y1) in edges if y0 <= ordinate < y1]
            if not spans:
                continue
            for column, sample in enumerate(pixels):
                x_center = 2*column + 1
                crossings = sum(x_center*den >= num for num,den in spans)
                if crossings % 2:
                    pixels[column] = (sample*(255-opacity) + foreground*opacity + 127) // 255
    for index, value in enumerate(value for row in raster for value in row):
        checksum = (31*checksum + value + index % 17) % 16777213
print(checksum)
