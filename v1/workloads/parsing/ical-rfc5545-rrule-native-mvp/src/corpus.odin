package ical

g_ics_buf: [MAX_ICS_CAP]u8

IcsWriter :: struct {
	pos: int,
}

iw_reset :: proc "contextless" (w: ^IcsWriter) {
	w.pos = 0
}

iw_str :: proc "contextless" (w: ^IcsWriter, s: string) {
	for i := 0; i < len(s); i += 1 {
		if w.pos < len(g_ics_buf) {
			g_ics_buf[w.pos] = s[i]
			w.pos += 1
		}
	}
}

build_kat_ics :: proc "contextless" () -> []u8 {
	w: IcsWriter
	iw_reset(&w)
	iw_str(&w, "BEGIN:VCALENDAR\r\n")
	iw_str(&w, "VERSION:2.0\r\n")
	iw_str(&w, "PRODID:-//glorp//iCal KAT//EN\r\n")
	// Event 0: Monthly last Friday (leap year Feb 2024 -> 2024-02-23, Mar 29, Apr 26, May 31)
	iw_str(&w, "BEGIN:VEVENT\r\n")
	iw_str(&w, "UID:kat-last-fri@glorp.test\r\n")
	iw_str(&w, "DTSTART;TZID=\"America/New_York\":20240201T150000\r\n")
	iw_str(&w, "SUMMARY:Monthly Release Train \r\n\tFolded Across Multiple \r\n Lines\r\n")
	iw_str(&w, "RRULE:FREQ=MONTHLY;BYDAY=-1FR;COUNT=4\r\n")
	iw_str(&w, "END:VEVENT\r\n")
	// Event 1: Bi-weekly MO,WE,FR with EXDATE
	iw_str(&w, "BEGIN:VEVENT\r\n")
	iw_str(&w, "UID:kat-weekly-exdate@glorp.test\r\n")
	iw_str(&w, "DTSTART:20260105T093000Z\r\n")
	iw_str(&w, "EXDATE:20260107T093000Z\r\n")
	iw_str(&w, "RRULE:FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE,FR;COUNT=4\r\n")
	iw_str(&w, "END:VEVENT\r\n")
	// Event 2: Leap year Feb 29
	iw_str(&w, "BEGIN:VEVENT\r\n")
	iw_str(&w, "UID:kat-leap@glorp.test\r\n")
	iw_str(&w, "DTSTART;VALUE=DATE:20240229\r\n")
	iw_str(&w, "RRULE:FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=29;COUNT=2\r\n")
	iw_str(&w, "END:VEVENT\r\n")
	iw_str(&w, "END:VCALENDAR\r\n")
	return g_ics_buf[:w.pos]
}

build_corp_ics :: proc "contextless" () -> []u8 {
	w: IcsWriter
	iw_reset(&w)
	iw_str(&w,
		"BEGIN:VCALENDAR\r\n" +
		"VERSION:2.0\r\n" +
		"PRODID:-//glorp//Corporate Schedule//EN\r\n" +
		"BEGIN:VTIMEZONE\r\n" +
		"TZID:America/New_York\r\n" +
		"BEGIN:STANDARD\r\n" +
		"TZOFFSETFROM:-0400\r\n" +
		"TZOFFSETTO:-0500\r\n" +
		"END:STANDARD\r\n" +
		"BEGIN:DAYLIGHT\r\n" +
		"TZOFFSETFROM:-0500\r\n" +
		"TZOFFSETTO:-0400\r\n" +
		"END:DAYLIGHT\r\n" +
		"END:VTIMEZONE\r\n" +
		"BEGIN:VTIMEZONE\r\n" +
		"TZID:Europe/Berlin\r\n" +
		"BEGIN:STANDARD\r\n" +
		"TZOFFSETFROM:+0200\r\n" +
		"TZOFFSETTO:+0100\r\n" +
		"END:STANDARD\r\n" +
		"BEGIN:DAYLIGHT\r\n" +
		"TZOFFSETFROM:+0100\r\n" +
		"TZOFFSETTO:+0200\r\n" +
		"END:DAYLIGHT\r\n" +
		"END:VTIMEZONE\r\n" +
		"BEGIN:VEVENT\r\n" +
		"UID:standup-core-01@corp.internal\r\n" +
		"DTSTART;TZID=\"America/New_York\":20260105T093000\r\n" +
		"DTEND;TZID=\"America/New_York\":20260105T094500\r\n" +
		"SUMMARY:Platform Engineering Daily \r\n Standup Sync\r\n" +
		"RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR;COUNT=20\r\n" +
		"EXDATE:20260119T093000,20260126T093000\r\n" +
		"BEGIN:VALARM\r\n" +
		"ACTION:DISPLAY\r\n" +
		"TRIGGER:-PT10M\r\n" +
		"END:VALARM\r\n" +
		"END:VEVENT\r\n" +
		"BEGIN:VEVENT\r\n" +
		"UID:sprint-retro-02@corp.internal\r\n" +
		"DTSTART;TZID=Europe/Berlin:20260109T140000\r\n" +
		"DTEND;TZID=Europe/Berlin:20260109T150000\r\n" +
		"SUMMARY:Bi-Weekly Sprint Review & \r\n\tArchitecture Retrospective\r\n" +
		"RRULE:FREQ=WEEKLY;INTERVAL=2;BYDAY=FR;UNTIL=20260630T235959Z\r\n" +
		"END:VEVENT\r\n" +
		"BEGIN:VEVENT\r\n" +
		"UID:sec-patch-tue-03@corp.internal\r\n" +
		"DTSTART:20260101T170000Z\r\n" +
		"SUMMARY:Monthly Patch Tuesday (2nd \r\n Tuesday)\r\n" +
		"RRULE:FREQ=MONTHLY;BYDAY=2TU;COUNT=12\r\n" +
		"END:VEVENT\r\n" +
		"BEGIN:VEVENT\r\n" +
		"UID:ledger-close-04@corp.internal\r\n" +
		"DTSTART:20260101T230000Z\r\n" +
		"SUMMARY:Month-End Financial Close (-1 \r\n day of month)\r\n" +
		"RRULE:FREQ=MONTHLY;BYMONTHDAY=-1;COUNT=12\r\n" +
		"END:VEVENT\r\n" +
		"BEGIN:VEVENT\r\n" +
		"UID:quarterly-board-05@corp.internal\r\n" +
		"DTSTART;TZID=\"America/New_York\":20260101T130000\r\n" +
		"SUMMARY:Quarterly Infrastructure Audit \r\n\t(Q1-Q4 1st Monday)\r\n" +
		"RRULE:FREQ=YEARLY;BYMONTH=1,4,7,10;BYDAY=1MO;COUNT=8\r\n" +
		"END:VEVENT\r\n" +
		"BEGIN:VEVENT\r\n" +
		"UID:oncall-handoff-06@corp.internal\r\n" +
		"DTSTART:20260201T080000Z\r\n" +
		"SUMMARY:Every 3 Days Oncall Rotation \r\n Handoff\r\n" +
		"RRULE:FREQ=DAILY;INTERVAL=3;COUNT=16\r\n" +
		"END:VEVENT\r\n" +
		"BEGIN:VEVENT\r\n" +
		"UID:annual-cert-07@corp.internal\r\n" +
		"DTSTART;VALUE=DATE:20260315\r\n" +
		"SUMMARY:Annual TLS Root Rotation\r\n" +
		"RRULE:FREQ=YEARLY;BYMONTH=3;BYMONTHDAY=15;COUNT=5\r\n" +
		"END:VEVENT\r\n" +
		"END:VCALENDAR\r\n")
	return g_ics_buf[:w.pos]
}
