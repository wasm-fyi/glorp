"""Reference range reservations with explicit owner and expiry indexes."""

from collections import defaultdict

digest = 17
for trace in range(31):
    owners = {}
    active = {}
    at = defaultdict(list)
    for tick in range(1,2401):
        for token in reversed(at.pop(tick, [])):
            details = active.get(token)
            if details is not None and details[0] == tick:
                _, keys = active.pop(token)
                for key in keys:
                    del owners[key]
                digest = (31*digest+3*token+19)%16777213
        action = (61*tick+17*trace+tick//19)%13
        prior = tick-1-(13*tick+59*trace)%37
        if action < 2:
            if prior in active:
                _, keys = active.pop(prior)
                for key in keys:
                    del owners[key]
                digest = (31*digest+7*prior+37)%16777213
            else:
                digest = (31*digest+17)%16777213
        elif action < 4:
            if prior in active:
                expiry, keys = active[prior]
                until = max(expiry+1,tick+3+(17*tick+31*trace)%49)
                active[prior] = until,keys
                at[until].append(prior)
                digest = (31*digest+5*prior+until)%16777213
            else:
                digest = (31*digest+23)%16777213
        else:
            width = 1+(19*tick+3*trace)%23
            offset = (37*tick+11*trace+17*(tick//71))%(576-width)
            keys = range(offset,offset+width)
            overlap = sum(key in owners for key in keys)
            if overlap:
                digest = (31*digest+13*overlap+offset)%16777213
            else:
                ttl = 5+(31*tick+13*trace)%41
                for key in keys:
                    owners[key] = tick
                active[tick] = tick+ttl, keys
                at[tick+ttl].append(tick)
                digest = (31*digest+11*width+offset+ttl)%16777213
    for position in range(576):
        digest = (31*digest+owners.get(position,0)+position)%16777213
print(digest)
