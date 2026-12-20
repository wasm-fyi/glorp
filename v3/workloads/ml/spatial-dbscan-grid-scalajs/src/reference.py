"""Reference DBSCAN using exhaustive pairwise radius checks."""

from collections import deque

digest = 17
for survey in range(42):
    points = []
    for index in range(384):
        center = index % 5
        cx = 12+(13*center+17*survey+center*survey)%37
        cy = 12+(19*center+23*survey+survey//7)%37
        if index % 9:
            x = cx+(17*index+29*survey+index//19)%17-8
            y = cy+(23*index+61*survey+index//7)%17-8
        else:
            x = (37*index+19*survey+index//13)%64
            y = (61*index+13*survey)%64
        points.append((x,y))
    graph = [[j for j,(u,v) in enumerate(points) if (x-u)**2+(y-v)**2<=49] for x,y in points]
    category = [0]*len(points)
    count = 0
    for seed, neighbors in enumerate(graph):
        if category[seed]:
            continue
        if len(neighbors)<5:
            category[seed] = -1
            continue
        count += 1
        category[seed] = count
        region = deque([seed])
        while region:
            point = region.popleft()
            for neighbor in graph[point]:
                if category[neighbor]>0:
                    continue
                if not category[neighbor] and len(graph[neighbor])>=5:
                    region.append(neighbor)
                category[neighbor] = count
    for label, neighbors in zip(category,graph):
        digest = (31*digest +17*(label+1)+len(neighbors))%16777213
    digest = (31*digest + count)%16777213
print(digest)
