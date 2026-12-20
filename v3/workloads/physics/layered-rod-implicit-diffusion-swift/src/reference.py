"""Fixed-point reference for an implicit one-dimensional heat equation."""

checksum = 17
for experiment in range(34):
    state = [2000+(37*x+23*experiment+53*(x//11)) % 331 for x in range(640)]
    links = [12+(7*i+61*experiment+19*(i//31)) % 57 for i in range(641)]
    lower, upper = links[:-1], links[1:]
    diagonal = []
    coupling = [0]
    for left,right in zip(lower,upper):
        pivot = 256+left+right-left*coupling[-1]//4096
        diagonal.append(pivot)
        coupling.append(4096*right//pivot)
    for instant in range(76):
        emitted = [256*t+((x%31+23)*(instant%11+4) if (x+29*instant+31*experiment)%79<17 else 0)
                   for x,t in enumerate(state)]
        emitted[0] += lower[0]*(1997+(17*instant+71*experiment)%493)
        emitted[-1] += upper[-1]*(1884+(11*instant+19*experiment)%421)
        forwarded = [0]
        for left, rhs, pivot in zip(lower,emitted,diagonal):
            forwarded.append((rhs + left*forwarded[-1])//pivot)
        cooled = 0
        reverse_state = []
        for rhs, right in zip(reversed(forwarded[1:]),reversed(coupling[1:])):
            cooled = rhs + right*cooled//4096
            reverse_state.append(cooled)
        state = list(reversed(reverse_state))
        for x in range(0,640,9):
            checksum = (31*checksum + state[x] + 7*x) % 16777213
print(checksum)
