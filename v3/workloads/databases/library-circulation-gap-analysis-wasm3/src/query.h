static const char reporting_query[] =
"WITH scan AS ( "
"SELECT *, LAG(day) OVER runner AS previous_day, "
"LAG(branch) OVER runner AS previous_branch "
"FROM event WINDOW runner AS (PARTITION BY title ORDER BY day, id) "
") "
"SELECT title % 16 AS collection, branch, COUNT(*), "
"SUM(day - previous_day), SUM(minutes) "
"FROM scan WHERE previous_day IS NOT NULL "
"AND (previous_branch <> branch OR day - previous_day > 3) "
"GROUP BY collection, branch ORDER BY collection, branch ";
