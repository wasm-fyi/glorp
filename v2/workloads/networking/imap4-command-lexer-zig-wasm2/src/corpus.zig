pub const IMAP_SESSION_CORPUS: []const u8 =
    "A001 CAPABILITY\r\n" ++
    "A002 LOGIN \"alice@example.com\" \"p@ss\\\"w0rd\\\\1\"\r\n" ++
    "A003 ENABLE UTF8=ACCEPT IMAP4rev2\r\n" ++
    "A004 NAMESPACE\r\n" ++
    "A005 LIST (SUBSCRIBED) \"\" \"*\" RETURN (CHILDREN STATUS (MESSAGES UNSEEN UIDNEXT))\r\n" ++
    "A006 STATUS \"Archive/2026\" (MESSAGES UIDNEXT UIDVALIDITY UNSEEN SIZE)\r\n" ++
    "A007 SELECT INBOX\r\n" ++
    "A008 SEARCH CHARSET UTF-8 (OR FLAGGED (AND UNSEEN LARGER 2048)) NOT SUBJECT \"Spam\" UID 1001:1020\r\n" ++
    "A009 UID SEARCH (OR (FROM \"alice@example.com\") (HEADER \"X-Priority\" \"1\")) UNDELETED\r\n" ++
    "A010 FETCH 1:5,8,12:* (UID FLAGS INTERNALDATE RFC822.SIZE BODY.PEEK[HEADER.FIELDS (FROM SUBJECT DATE MESSAGE-ID)]<0.256> BODY[1.2.MIME])\r\n" ++
    "A011 UID FETCH 1005:1012 FULL\r\n" ++
    "A012 STORE 2:4 +FLAGS.SILENT (\\Seen \\Flagged)\r\n" ++
    "A013 UID STORE 1010,1015 +FLAGS (\\Deleted)\r\n" ++
    "A014 APPEND INBOX (\\Seen \\Flagged) \"18-Dec-2026 16:30:00 -0800\" {55}\r\n" ++
    "Subject: Sync Literal\r\n\r\nHello from RFC 9051 sync body!\r\n" ++
    "A015 APPEND \"Sent Items\" (\\Seen) {63+}\r\n" ++
    "Subject: LITERAL+ Non-Sync\r\n\r\nStreaming non-synchronizing body!\r\n" ++
    "A016 APPEND INBOX (\\Draft) ~{46+}\r\n" ++
    "Subject: Binary\r\n\r\n\x00\x01\x02\x03BinaryPayload0123456789\r\n" ++
    "A017 UID EXPUNGE 1010:1015\r\n" ++
    "A018 UID MOVE 1002:1004 \"Archive/2026\"\r\n" ++
    "A019 IDLE\r\n" ++
    "DONE\r\n" ++
    "A020 CLOSE\r\n" ++
    "A021 LOGOUT\r\n";

pub const IMAP_ADVERSARIAL_CORPUS: []const u8 =
    "B+1 NOOP\r\n" ++ // invalid '+' in tag
    "B002 FETCH 0:5 FLAGS\r\n" ++ // invalid nz-number 0 in sequence-set
    "B003 STORE 1:2 *FLAGS (\\Seen)\r\n" ++ // invalid store mode
    "B004 FROBNICATE 1\r\n" ++ // unknown command
    "B005 SEARCH (UNCLOSED\r\n"; // unclosed parenthesis
