"""Circulation reporting queries and independent result models."""

from collections import defaultdict
from itertools import pairwise

TRACES = 4
RECORDS = 8192

QUERIES = {
    "library-circulation-branch-medium-ranking": (
        "Ranks the busiest circulation media per branch and week using grouped renewals and a partitioned SQL window.",
        """WITH counts AS (
              SELECT day / 7 AS week, branch, medium, COUNT(*) AS visits,
                     SUM(minutes) AS minutes, SUM(renewed) AS renewals
              FROM event GROUP BY week, branch, medium
            ), ordered AS (
              SELECT *, ROW_NUMBER() OVER (
                PARTITION BY week, branch ORDER BY minutes DESC, medium
              ) AS preference FROM counts
            )
            SELECT week, branch, medium, visits, minutes, renewals
            FROM ordered WHERE preference <= 3 ORDER BY week, branch, preference""",
    ),
    "library-cross-branch-overlap-retention": (
        "Joins time-adjacent checkouts of the same title across branches and ranks branch-pair overlap by week.",
        """WITH overlap AS (
              SELECT a.day / 7 AS week, a.branch, b.branch AS partner,
                     COUNT(*) AS pairs, SUM(b.minutes) AS minutes
              FROM event a JOIN event b ON a.title = b.title AND a.id < b.id
               AND b.day BETWEEN a.day AND a.day + 2
              WHERE a.branch <> b.branch GROUP BY week, a.branch, partner
            ), ordered AS (
              SELECT *, ROW_NUMBER() OVER (
                PARTITION BY week, branch ORDER BY pairs DESC, partner
              ) AS preference FROM overlap
            )
            SELECT week, branch, partner, pairs, minutes
            FROM ordered WHERE preference <= 2 ORDER BY week, branch, preference""",
    ),
    "library-circulation-gap-analysis": (
        "Measures consecutive checkout gaps for each title, retaining transitions between branches and delayed renewals.",
        """WITH scan AS (
              SELECT *, LAG(day) OVER runner AS previous_day,
                     LAG(branch) OVER runner AS previous_branch
              FROM event WINDOW runner AS (PARTITION BY title ORDER BY day, id)
            )
            SELECT title % 16 AS collection, branch, COUNT(*),
                   SUM(day - previous_day), SUM(minutes)
            FROM scan WHERE previous_day IS NOT NULL
              AND (previous_branch <> branch OR day - previous_day > 3)
            GROUP BY collection, branch ORDER BY collection, branch""",
    ),
    "library-regional-hierarchy-rollup": (
        "Traverses a branch directory recursively and aggregates local circulation into regional totals at each ancestor depth.",
        """WITH RECURSIVE lineage(branch, ancestor, depth) AS (
              SELECT id, id, 0 FROM branch
              UNION ALL
              SELECT lineage.branch, branch.parent, depth + 1
              FROM lineage JOIN branch ON branch.id = lineage.ancestor WHERE branch.parent >= 0
            )
            SELECT lineage.ancestor, lineage.depth, event.day / 7, COUNT(*),
                   SUM(event.minutes), SUM(event.renewed)
            FROM event JOIN lineage ON event.branch = lineage.branch
            GROUP BY lineage.ancestor, lineage.depth, event.day / 7
            ORDER BY lineage.ancestor, lineage.depth, event.day / 7""",
    ),
}


def fixture(trace):
    for i in range(RECORDS):
        day = (i // 213 + 7 * trace) % 39
        branch = (31 * i + 17 * (i // 13) + 11 * trace) % 48
        title = (73 * i + 29 * (i // 19) + 43 * trace) % 911
        medium = (title // 7 + trace + 11 * i) % 5
        minutes = 5 + (53 * title + 17 * branch + 83 * i) % 421
        renewed = (7 * i + title + trace) % 17 <= 5
        yield i, day, branch, title, medium, minutes, int(renewed)


def per_medium(records):
    by = defaultdict(lambda: [0, 0, 0])
    for _, day, branch, _, medium, minutes, renewed in records:
        metric = by[day // 7, branch, medium]
        metric[0] += 1
        metric[1] += minutes
        metric[2] += renewed
    groups = defaultdict(list)
    for (week, branch, medium), (visits, minutes, renewals) in by.items():
        groups[week, branch].append((medium, visits, minutes, renewals))
    for (week, branch), metrics in sorted(groups.items()):
        for metric in sorted(metrics, key=lambda row: (-row[2], row[0]))[:3]:
            yield (week, branch, *metric)


def overlaps(records):
    titles = defaultdict(list)
    for row in records:
        titles[row[3]].append(row)
    groups = defaultdict(lambda: [0, 0])
    for history in titles.values():
        for i, first in enumerate(history):
            day, branch = first[1:3]
            for second in history[i + 1:]:
                next_day, partner, minutes = second[1], second[2], second[5]
                if partner == branch or not day <= next_day <= day + 2:
                    continue
                counter = groups[day // 7, branch, partner]
                counter[0] += 1
                counter[1] += minutes
    pairs = defaultdict(list)
    for (week, branch, partner), metrics in groups.items():
        pairs[week, branch].append((partner, *metrics))
    for (week, branch), ranked in sorted(pairs.items()):
        for metric in sorted(ranked, key=lambda row: (-row[1], row[0]))[:2]:
            yield (week, branch, *metric)


def delays(records):
    titles = defaultdict(list)
    for row in records:
        titles[row[3]].append(row)
    gaps = defaultdict(lambda: [0, 0, 0])
    for title, history in titles.items():
        for old, new in pairwise(sorted(history, key=lambda row: (row[1], row[0]))):
            delay = new[1] - old[1]
            if old[2] == new[2] and delay <= 3:
                continue
            metric = gaps[title % 16, new[2]]
            metric[0] += 1
            metric[1] += delay
            metric[2] += new[5]
    for key, metrics in sorted(gaps.items()):
        yield (*key, *metrics)


def hierarchy(records):
    totals = defaultdict(lambda: [0, 0, 0])
    for _, day, branch, _, _, minutes, renewed in records:
        ancestor, depth = branch, 0
        while ancestor >= 0:
            metric = totals[ancestor, depth, day // 7]
            metric[0] += 1
            metric[1] += minutes
            metric[2] += renewed
            ancestor = (ancestor - 1) // 3 if ancestor else -1
            depth += 1
    for key, metrics in sorted(totals.items()):
        yield (*key, *metrics)


def checksums():
    models = [per_medium, overlaps, delays, hierarchy]
    for name, model in zip(QUERIES, models):
        digest = 17
        for trace in range(TRACES):
            for row in model(list(fixture(trace))):
                for number in row:
                    digest = (31 * digest + number) % 16777213
        yield name, digest


if __name__ == "__main__":
    import json
    print(json.dumps(dict(checksums()), indent=2))
