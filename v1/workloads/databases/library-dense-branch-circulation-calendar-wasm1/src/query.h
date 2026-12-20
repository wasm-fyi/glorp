static const char reporting_query[] =
"WITH RECURSIVE week(n) AS (VALUES(0) UNION ALL SELECT n+1 FROM week WHERE n<5), "
"media(n) AS (VALUES(0) UNION ALL SELECT n+1 FROM media WHERE n<4), "
"counts AS ( "
"SELECT day/7 AS week, branch, medium, COUNT(*) AS events, SUM(minutes) AS minutes "
"FROM event GROUP BY week, branch, medium "
") "
"SELECT week.n, branch.id, media.n, COALESCE(counts.events,0), COALESCE(counts.minutes,0) "
"FROM week CROSS JOIN branch CROSS JOIN media "
"LEFT JOIN counts ON counts.week=week.n AND counts.branch=branch.id AND counts.medium=media.n "
"ORDER BY week.n, branch.id, media.n ";
