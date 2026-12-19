import { abort } from "./abort";
import {
  approxFilters,
  extFilters,
  flt_count,
  flt_hash,
  flt_reset,
  hexEscapesDecoded,
  parseErrors,
  parseLdapFilter,
  substrFilters,
} from "./parser";

@inline
function mix(h: u32, v: u32): u32 {
  return (h ^ v) * 16777619;
}

const VALID_FILTERS: string[] = [
  "(&(objectClass=user)(!(cn=*admin*svc*)))",
  "(|(cn=Babs Jensen)(sn=J*n*s\\2a)(mail~=babs\\28test\\29@example.org))",
  "(&(objectCategory=person)(userAccountControl:1.2.840.113556.1.4.803:=2)(whenCreated>=20240101000000.0Z)(!(badLogonCount<=0)))",
  "(&(|(ou:dn:=Engineering)(:dn:2.5.13.5:=Alice\\5cBob))(jpegPhoto=*))",
  "(&(description=parens \\28a\\29 and star \\2a and nul \\00)(uid=svc-*))",
];

const INVALID_FILTERS: string[] = [
  "(&(objectClass=user)",        // missing closing paren
  "(&)",                         // empty AND filterlist
  "(cn=bad(paren)",              // unescaped '(' inside assertion
  "(sn~=wild*card)",             // unescaped '*' in ~= approx match
  "(cn=bad\\ZZescape)",          // invalid hex escape
];

export function benchmark(): u32 {
  const _keepAbort = abort;
  let h: u32 = 2166136261;

  for (let round: i32 = 0; round < 32; round++) {
    flt_reset();
    for (let i: i32 = 0; i < VALID_FILTERS.length; i++) {
      const root = parseLdapFilter(VALID_FILTERS[i]);
      if (parseErrors != 0) {
        return <u32>(0xDEAD0000 | (i << 8) | (parseErrors & 0xFF));
      }
      const fh = flt_hash(root);
      h = mix(h, <u32>(fh & 0xFFFFFFFF));
      h = mix(h, <u32>((fh >> 32) & 0xFFFFFFFF));
    }
    if (hexEscapesDecoded == 0 || substrFilters == 0 || approxFilters == 0 || extFilters == 0) {
      return 0xDEAD1000;
    }
    h = mix(h, <u32>flt_count());

    for (let j: i32 = 0; j < INVALID_FILTERS.length; j++) {
      const _bad = parseLdapFilter(INVALID_FILTERS[j]);
      if (parseErrors == 0) {
        return <u32>(0xDEAD2000 | j);
      }
      h = mix(h, <u32>parseErrors);
    }
  }

  return h;
}
