static const char reporting_query[] =
"WITH counts AS ( "
"SELECT day / 7 AS week, branch, medium, COUNT(*) AS visits, "
"SUM(minutes) AS minutes, SUM(renewed) AS renewals "
"FROM event GROUP BY week, branch, medium "
"), ordered AS ( "
"SELECT *, ROW_NUMBER() OVER ( "
"PARTITION BY week, branch ORDER BY minutes DESC, medium "
") AS preference FROM counts "
") "
"SELECT week, branch, medium, visits, minutes, renewals "
"FROM ordered WHERE preference <= 3 ORDER BY week, branch, preference ";
