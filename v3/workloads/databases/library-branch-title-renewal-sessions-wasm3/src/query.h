static const char reporting_query[] =
"WITH history AS ( "
"SELECT *, LAG(day) OVER (PARTITION BY title ORDER BY day,id) AS previous "
"FROM event "
"), marked AS ( "
"SELECT *, SUM(CASE WHEN previous IS NULL OR day - previous > 2 OR renewed = 0 "
"THEN 1 ELSE 0 END) "
"OVER (PARTITION BY title ORDER BY day,id) AS session "
"FROM history "
") "
"SELECT title, session, MIN(day), MAX(day), SUM(minutes), COUNT(DISTINCT branch) "
"FROM marked GROUP BY title, session "
"HAVING COUNT(*) > 1 ORDER BY title, session ";
