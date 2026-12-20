static const char reporting_query[] =
"WITH ranked AS ( "
"SELECT day/7 AS week, branch, minutes, "
"ROW_NUMBER() OVER (PARTITION BY day/7, branch ORDER BY minutes, id) AS rank, "
"COUNT(*) OVER (PARTITION BY day/7, branch) AS entries "
"FROM event "
") "
"SELECT week, branch, entries, minutes FROM ranked "
"WHERE rank = (entries + 1) / 2 ORDER BY week, branch ";
