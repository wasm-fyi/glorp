static const char reporting_query[] =
"WITH title_cohort AS ( "
"SELECT DISTINCT title FROM event WHERE day<14 AND renewed=1 "
") "
"SELECT (title*31+17)%48 AS destination, COUNT(*), SUM(title) "
"FROM title_cohort "
"WHERE NOT EXISTS ( "
"SELECT 1 FROM event WHERE event.title=title_cohort.title "
"AND event.branch=(title_cohort.title*31+17)%48 AND event.day>=14 "
") "
"GROUP BY destination ORDER BY destination ";
