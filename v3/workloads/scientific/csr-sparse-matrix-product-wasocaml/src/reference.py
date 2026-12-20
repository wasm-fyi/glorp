"""Dense dot products as a reference for the CSR multiplication."""

digest = 17
for trial in range(71):
    left = [[(31*r+61*c+17*trial)%25-12 if (37*r+19*c+11*trial+r*c)%53 < 13 else 0
             for c in range(57)] for r in range(44)]
    right = [[(13*r+29*c+37*trial)%31-15 if (61*r+11*c+17*trial+r*c)%67 < 15 else 0
              for r in range(57)] for c in range(49)]
    for row, values in enumerate(left):
        result = [sum(a*b for a,b in zip(values,weights)) for weights in right]
        entries = [(col,v) for col,v in enumerate(result) if v]
        for col, value in entries:
            digest = (31*digest+60001+value+31*col)%16777213
        digest = (31*digest+len(entries)+7*row)%16777213
print(digest)
