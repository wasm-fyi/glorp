static const char reporting_query[] =
"WITH overlap AS ( "
"SELECT a.day / 7 AS week, a.branch, b.branch AS partner, "
"COUNT(*) AS pairs, SUM(b.minutes) AS minutes "
"FROM event a JOIN event b ON a.title = b.title AND a.id < b.id "
"AND b.day BETWEEN a.day AND a.day + 2 "
"WHERE a.branch <> b.branch GROUP BY week, a.branch, partner "
"), ordered AS ( "
"SELECT *, ROW_NUMBER() OVER ( "
"PARTITION BY week, branch ORDER BY pairs DESC, partner "
") AS preference FROM overlap "
") "
"SELECT week, branch, partner, pairs, minutes "
"FROM ordered WHERE preference <= 2 ORDER BY week, branch, preference ";
