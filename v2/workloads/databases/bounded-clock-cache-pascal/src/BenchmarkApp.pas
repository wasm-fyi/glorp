library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_pages: array[0..26] of LongInt;
  v_accessed: array[0..26] of LongInt;
  v_dirty: array[0..26] of LongInt;
  v_owner: array[0..175] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_tenant: LongInt;
  v_i: LongInt;
  v_hand: LongInt;
  v_operation: LongInt;
  v_phase: LongInt;
  v_page: LongInt;
  v_entry: LongInt;
  v_outcome: LongInt;
begin
  FillChar(v_pages, SizeOf(v_pages), 0);
  FillChar(v_accessed, SizeOf(v_accessed), 0);
  FillChar(v_dirty, SizeOf(v_dirty), 0);
  FillChar(v_owner, SizeOf(v_owner), 0);
  v_digest := 17;
  for v_tenant := 0 to (53 - 1) do begin
    for v_i := 0 to (176 - 1) do begin
      v_owner[v_i] := (-1);
    end;
    for v_i := 0 to (27 - 1) do begin
      v_pages[v_i] := (-1);
      v_accessed[v_i] := 0;
      v_dirty[v_i] := 0;
    end;
    v_hand := 0;
    for v_operation := 0 to (2411 - 1) do begin
      v_phase := (((v_operation div 113) + (v_tenant * 5)) mod 8);
      v_page := ((((v_phase * 17) + (v_operation * 13)) + ((v_operation div 41) * 31)) mod 176);
      v_entry := v_owner[v_page];
      v_outcome := 1;
      if (v_entry < 0) then begin
        v_outcome := 5;
        while (v_accessed[v_hand] <> 0) do begin
          v_accessed[v_hand] := 0;
          v_hand := ((v_hand + 1) mod 27);
        end;
        v_entry := v_hand;
        if (v_pages[v_entry] >= 0) then begin
          v_owner[v_pages[v_entry]] := (-1);
          if (v_dirty[v_entry] <> 0) then begin
            v_outcome := (v_outcome + 17);
          end;
        end;
        v_dirty[v_entry] := 0;
        v_pages[v_entry] := v_page;
        v_owner[v_page] := v_entry;
        v_hand := ((v_hand + 1) mod 27);
      end;
      v_accessed[v_entry] := 1;
      if (((v_operation + (v_tenant * 7)) mod 31) < 7) then begin
        v_dirty[v_entry] := 1;
      end;
      v_digest := (((((v_digest * 31) + (11 * v_page)) + (7 * v_outcome)) + v_hand) mod 16777213);
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
