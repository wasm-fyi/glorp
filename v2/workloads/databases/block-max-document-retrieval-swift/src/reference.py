"""Calculate ranked search results without upper-bound pruning."""

from heapq import nlargest

digest = 17
for edition in range(32):
    normalized = []
    for document in range(1536):
        length = 1 + (5*document + 11*edition + document//41) % 19
        row = []
        for term in range(32):
            tf = max(0,(document*(17+4*term)+43*term+37*edition+11*(document//17)) % 31-14)
            weight = 1+(13*term+3*edition)%17
            row.append(16*weight*tf//(tf+3+length))
        normalized.append(row)
    for query in range(82):
        terms = [(7*term+13*query+17*edition+19*(query//11))%32 for term in range(6)]
        results = nlargest(8,((sum(row[term] for term in terms),-doc)
                              for doc,row in enumerate(normalized)))
        for score, inverted_index in results:
            digest = (31*digest-13*inverted_index+17*score) % 16777213
print(digest)
