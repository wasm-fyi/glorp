import "./abort";
import {
  arenaReset,
  gCommentCount,
  gMaxCommentDepth,
  loadSourceUnfolded,
} from "./cfws_lexer";
import {
  gGroupCount,
  gMboxCount,
  hashParsedResults,
  parseAddressListRange,
  parseMessageHeaders,
  resetParsedAddrs,
} from "./addr_parser";

function mix64(h: u64, v: u64): u64 {
  const x = (h ^ v) * 1099511628211;
  return x ^ (x >> 31);
}

const SAMPLE_MESSAGE_HEADERS: string =
  "From: \"Ada Lovelace (Math)\" (Chief (Engine) Analyst) <ada.lovelace@analytical.example.org>\r\n" +
  "To: Engineering Team: \"Grace \\\"Compiler\\\" Hopper\" <grace@navy.mil>,\r\n" +
  "    Alan Turing (Bletchley (Hut 8)) <alan.turing(crypt)@bletchley.example.uk>;,\r\n" +
  "    <postmaster@[192.0.2.42]>\r\n" +
  "Cc: Undisclosed Recipients:;, \"O'Connor, Sean\" <sean.o+tag@sub.domain.org>\r\n" +
  "Reply-To: \"Support \\\\ Desk\" <support(24\\(7\\))@help.example.com>\r\n" +
  "Subject: RFC 5322 Folding & CFWS Test\r\n" +
  "Date: Fri, 18 Dec 2026 15:19:00 -0800\r\n\r\n";

export function benchmark(): u64 {
  let h: u64 = 14695981039346656037;
  arenaReset();
  resetParsedAddrs();

  // 1. Parse full folded RFC 5322 message header block
  const hdrLen = loadSourceUnfolded(SAMPLE_MESSAGE_HEADERS);
  if (hdrLen <= 0) return 0xDEAD0001;
  const hdrCnt = parseMessageHeaders(hdrLen);
  if (hdrCnt != 4) return 0xDEAD0002;
  // Mailboxes: ada, grace, alan, postmaster, sean, support = 6; Groups: Engineering Team, Undisclosed Recipients = 2
  if (gMboxCount != 6 || gGroupCount != 2) return 0xDEAD0003;
  h = hashParsedResults(h);

  // 2. Torture-test standalone RFC 5322 address lists
  const validAddrLists: StaticArray<string> = [
    "simple@example.com",
    "\"very.(),:;<>[]\\\".VERY.\\\"very@\\\\ \\\"very\\\".unusual\"@strange.example.com",
    "Pete(A nice \\) comment (nested (deep))) <pete(his account)@silly.test(his host)>",
    "A Group(Some people):Chris Jones <c@(Chris's host.)public.example>, joe@example.org, John <jdoe@one.test> (my dear friend); (the end of the group)",
    "\"John, Doe\" <john.doe@[IPv6:2001:db8::1]>, empty-group:;",
    "user . name @ sub . example . org",
    "<bare-angle@example.net>",
  ];

  let maxDepthObserved: i32 = 0;
  let totalComments: i32 = 0;
  for (let i: i32 = 0; i < validAddrLists.length; i++) {
    arenaReset();
    resetParsedAddrs();
    const len = loadSourceUnfolded(validAddrLists[i]);
    if (len <= 0 || !parseAddressListRange(0, len)) {
      return 0xDEAD0010 + <u64>i;
    }
    if (gMaxCommentDepth > maxDepthObserved) maxDepthObserved = gMaxCommentDepth;
    totalComments += gCommentCount;
    h = hashParsedResults(h);
  }
  if (maxDepthObserved < 3 || totalComments < 5) return 0xDEAD0020;
  h = mix64(h, (<u64>maxDepthObserved << 16) | <u64>totalComments);

  // 3. Reject malformed RFC 5322 addresses
  const invalidAddrLists: StaticArray<string> = [
    "",
    "missing-at-sign.example.com",
    "two..dots@example.com",
    ".leadingdot@example.com",
    "unclosed(comment(nested)@example.com",
    "\"unclosed quote <a@b.com>",
    "Unclosed Group: a@b.com",
    "bad@[nested[bracket]]",
  ];
  for (let i: i32 = 0; i < invalidAddrLists.length; i++) {
    arenaReset();
    resetParsedAddrs();
    const len = loadSourceUnfolded(invalidAddrLists[i]);
    if (len >= 0 && parseAddressListRange(0, len)) {
      return 0xDEAD0030 + <u64>i;
    }
    h = mix64(h, <u64>(i + 555));
  }

  return h;
}
