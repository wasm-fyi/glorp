"""Contour topology from exact cell-edge classifications on a fixed grid."""

from itertools import pairwise

checksum = 17
for sheet in range(39):
    phase = 29*sheet
    levels = [[((col-20)**2 + (row-29)**2 + 31*row + 2*col*row + phase) % 317 - 100
               + (11*col + 17*row + 19*sheet) % 61 for col in range(56)] for row in range(46)]
    for contour in range(7):
        height = -24 + 41*contour + sheet % 11
        for row in range(45):
            for col in range(55):
                cell = row*56+col
                corners = (levels[row][col], levels[row][col+1], levels[row+1][col+1], levels[row+1][col])
                crossings = []
                for face, (near, far) in enumerate(pairwise(corners+(corners[0],))):
                    low, high = sorted((near,far))
                    if low < height <= high:
                        crossings.append(face*65 + 64*(height-near)//(far-near))
                if len(crossings) == 2:
                    segments = [crossings]
                elif len(crossings) == 4:
                    edges = ((0,1),(2,3)) if (sum(corners) >= 4*height) == (corners[0] >= height) else ((0,3),(1,2))
                    segments = [(crossings[a],crossings[b]) for a,b in edges]
                else:
                    segments = []
                for start,end in segments:
                    checksum = (31*checksum+13*start+17*end+cell) % 16777213
        checksum = (31*checksum+height+100) % 16777213
print(checksum)
