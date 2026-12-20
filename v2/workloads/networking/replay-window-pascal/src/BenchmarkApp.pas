library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_seen: array[0..767] of LongInt;
  v_high: array[0..15] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_i: LongInt;
  v_digest: LongInt;
  v_tick: LongInt;
  v_lane: LongInt;
  v_absolute: LongInt;
  v_wire: LongInt;
  v_center: LongInt;
  v_offset: LongInt;
  v_sequence: LongInt;
  v_status: LongInt;
  v_slot: LongInt;
begin
  FillChar(v_seen, SizeOf(v_seen), 0);
  FillChar(v_high, SizeOf(v_high), 0);
  for v_i := 0 to (768 - 1) do begin
    v_seen[v_i] := (-1);
  end;
  for v_i := 0 to (16 - 1) do begin
    v_high[v_i] := (65515 + v_i);
  end;
  v_digest := 17;
  for v_tick := 0 to (4832 - 1) do begin
    v_lane := (((v_tick * 13) + (v_tick div 21)) mod 16);
    v_absolute := ((65500 + (v_tick div 5)) + v_lane);
    if ((v_tick mod 11) < 3) then begin
      v_absolute := (v_absolute - ((v_tick * 9) mod 55));
    end;
    v_wire := (v_absolute mod 65536);
    v_center := v_high[v_lane];
    v_offset := ((((v_wire - (v_center mod 65536)) + 98304) mod 65536) - 32768);
    v_sequence := (v_center + v_offset);
    v_status := 1;
    if (v_offset <= (-48)) then begin
      v_status := 3;
    end else begin
      v_slot := ((v_lane * 48) + (v_sequence mod 48));
      if (v_seen[v_slot] = v_sequence) then begin
        v_status := 2;
      end else begin
        v_seen[v_slot] := v_sequence;
        if (v_sequence > v_center) then begin
          v_high[v_lane] := v_sequence;
        end;
      end;
    end;
    v_digest := (((((v_digest * 31) + (v_lane * 3)) + (v_status * 113)) + (v_wire mod 149)) mod 16777213);
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
