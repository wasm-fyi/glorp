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


QUERIES.update({
    "library-weekly-checkout-duration-median": (
        "Computes median checkout processing duration by branch and week with a stable ranked window.",
        """WITH ranked AS (
             SELECT day/7 AS week, branch, minutes,
                    ROW_NUMBER() OVER (PARTITION BY day/7, branch ORDER BY minutes, id) AS rank,
                    COUNT(*) OVER (PARTITION BY day/7, branch) AS entries
             FROM event
           )
           SELECT week, branch, entries, minutes FROM ranked
           WHERE rank = (entries + 1) / 2 ORDER BY week, branch""",
    ),
    "library-branch-title-renewal-sessions": (
        "Stitches consecutive renewals into lending sessions and reports each session's extent and consumption.",
        """WITH history AS (
             SELECT *, LAG(day) OVER (PARTITION BY title ORDER BY day,id) AS previous
             FROM event
           ), marked AS (
             SELECT *, SUM(CASE WHEN previous IS NULL OR day - previous > 2 OR renewed = 0
                                THEN 1 ELSE 0 END)
               OVER (PARTITION BY title ORDER BY day,id) AS session
             FROM history
           )
           SELECT title, session, MIN(day), MAX(day), SUM(minutes), COUNT(DISTINCT branch)
           FROM marked GROUP BY title, session
           HAVING COUNT(*) > 1 ORDER BY title, session""",
    ),
    "library-dense-branch-circulation-calendar": (
        "Densifies a six-week circulation calendar with empty branch and media cells before computing totals.",
        """WITH RECURSIVE week(n) AS (VALUES(0) UNION ALL SELECT n+1 FROM week WHERE n<5),
           media(n) AS (VALUES(0) UNION ALL SELECT n+1 FROM media WHERE n<4),
           counts AS (
             SELECT day/7 AS week, branch, medium, COUNT(*) AS events, SUM(minutes) AS minutes
             FROM event GROUP BY week, branch, medium
           )
           SELECT week.n, branch.id, media.n, COALESCE(counts.events,0), COALESCE(counts.minutes,0)
           FROM week CROSS JOIN branch CROSS JOIN media
           LEFT JOIN counts ON counts.week=week.n AND counts.branch=branch.id AND counts.medium=media.n
           ORDER BY week.n, branch.id, media.n""",
    ),
    "library-circulation-return-threshold-histograms": (
        "Builds per-medium return workload histograms with conditional renewal and long-session totals.",
        """SELECT day/13 AS period, medium, minutes/63 AS bucket,
                  COUNT(*), SUM(CASE WHEN renewed=1 THEN minutes ELSE 0 END),
                  SUM(CASE WHEN minutes>=180 THEN 1 ELSE 0 END)
           FROM event GROUP BY period, medium, bucket ORDER BY period, medium, bucket""",
    ),
    "library-title-retention-set-intersection": (
        "Finds titles active at both ends of the reporting period while excluding titles with advertising-week spikes.",
        """WITH retained AS (
              SELECT title FROM event WHERE day<14 AND medium IN (0,2)
              INTERSECT
              SELECT title FROM event WHERE day>=24 AND renewed=1
              EXCEPT
              SELECT title FROM event WHERE day BETWEEN 14 AND 23 AND minutes>=418
            )
            SELECT title%16 AS category, COUNT(*), SUM(title) FROM retained GROUP BY category ORDER BY category""",
    ),
    "library-catalog-availability-anti-join": (
        "Finds recently active titles with no checkout at their assigned regional branch using an indexed anti-join.",
        """WITH title_cohort AS (
             SELECT DISTINCT title FROM event WHERE day<14 AND renewed=1
           )
           SELECT (title*31+17)%48 AS destination, COUNT(*), SUM(title)
           FROM title_cohort
           WHERE NOT EXISTS (
             SELECT 1 FROM event WHERE event.title=title_cohort.title
              AND event.branch=(title_cohort.title*31+17)%48 AND event.day>=14
           )
           GROUP BY destination ORDER BY destination""",
    ),
})


def checkout_median(records):
    durations = defaultdict(list)
    for _, day, branch, _, _, minutes, _ in records:
        durations[day // 7, branch].append(minutes)
    for pair, values in sorted(durations.items()):
        values.sort()
        yield (*pair, len(values), values[(len(values) - 1) // 2])


def renewal_sessions(records):
    branches = defaultdict(list)
    for item in records:
        branches[item[3]].append(item)
    for title, history in sorted(branches.items()):
        sessions = []
        for _, day, branch, _, _, minutes, renewed in sorted(history, key=lambda row: (row[1], row[0])):
            if not sessions or day > sessions[-1][-1][0] + 2 or not renewed:
                sessions.append([])
            sessions[-1].append((day, minutes, branch))
        for number, observations in enumerate(sessions, 1):
            if len(observations) > 1:
                yield (title, number, observations[0][0], observations[-1][0],
                       sum(duration for _, duration, _ in observations),
                       len({branch for _, _, branch in observations}))


def calendar(records):
    days = defaultdict(list)
    for _, day, branch, _, media, minutes, _ in records:
        days[day // 7, branch, media].append(minutes)
    for week in range(6):
        for branch in range(48):
            for media in range(5):
                durations = days[week, branch, media]
                yield week, branch, media, len(durations), sum(durations)


def threshold_histograms(records):
    buckets = defaultdict(list)
    for _, day, _, _, media, minutes, renewed in records:
        buckets[day // 13, media, minutes // 63].append((minutes, renewed))
    for key, observations in sorted(buckets.items()):
        yield (*key, len(observations),
               sum(minutes for minutes, renewed in observations if renewed),
               sum(minutes >= 180 for minutes, _ in observations))


def retention_sets(records):
    early, late, exclusions = set(), set(), set()
    for _, day, branch, title, medium, minutes, renewed in records:
        if day < 14 and medium in (0, 2):
            early.add(title)
        if day >= 24 and renewed:
            late.add(title)
        if 14 <= day <= 23 and minutes >= 418:
            exclusions.add(title)
    accum = defaultdict(list)
    for title in (early & late) - exclusions:
        accum[title % 16].append(title)
    for branch, books in sorted(accum.items()):
        yield branch, len(books), sum(books)


def availability(records):
    active, future = set(), set()
    for _, day, branch, title, _, _, renewed in records:
        if day < 14 and renewed:
            active.add(title)
        if day >= 14:
            future.add((branch, title))
    missing = defaultdict(list)
    for title in active:
        destination = (title * 31 + 17) % 48
        if (destination, title) not in future:
            missing[destination].append(title)
    for destination, titles in sorted(missing.items()):
        yield destination, len(titles), sum(titles)


def checksums():
    models = [per_medium, overlaps, delays, hierarchy, checkout_median, renewal_sessions,
              calendar, threshold_histograms, retention_sets, availability]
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
