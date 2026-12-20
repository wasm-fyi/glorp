static const char reporting_query[] =
"WITH retained AS ( "
"SELECT title FROM event WHERE day<14 AND medium IN (0,2) "
"INTERSECT "
"SELECT title FROM event WHERE day>=24 AND renewed=1 "
"EXCEPT "
"SELECT title FROM event WHERE day BETWEEN 14 AND 23 AND minutes>=418 "
") "
"SELECT title%16 AS category, COUNT(*), SUM(title) FROM retained GROUP BY category ORDER BY category ";
