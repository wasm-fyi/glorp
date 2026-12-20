library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_occupied: array[0..639] of LongInt;
  v_origins: array[0..70] of LongInt;
  v_lengths: array[0..70] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_volume: LongInt;
  v_i: LongInt;
  v_handle: LongInt;
  v_event: LongInt;
  v_sector: LongInt;
  v_span: LongInt;
  v_free: LongInt;
  v_start: LongInt;
begin
  FillChar(v_occupied, SizeOf(v_occupied), 0);
  FillChar(v_origins, SizeOf(v_origins), 0);
  FillChar(v_lengths, SizeOf(v_lengths), 0);
  v_digest := 17;
  for v_volume := 0 to (31 - 1) do begin
    for v_i := 0 to (640 - 1) do begin
      v_occupied[v_i] := 0;
    end;
    for v_handle := 0 to (71 - 1) do begin
      v_lengths[v_handle] := 0;
    end;
    for v_event := 0 to (1196 - 1) do begin
      v_handle := ((((v_event * 19) + ((v_event div 71) * 17)) + (v_volume * 11)) mod 71);
      for v_sector := v_origins[v_handle] to ((v_origins[v_handle] + v_lengths[v_handle]) - 1) do begin
        v_occupied[v_sector] := 0;
      end;
      v_lengths[v_handle] := 0;
      if (((v_event + (v_volume * 7)) mod 11) < 3) then begin
        v_digest := ((((v_digest * 31) + v_handle) + 1) mod 16777213);
        Continue;
      end;
      v_span := (2 + ((((v_event * 31) + (v_volume * 19)) + ((v_event div 59) * 7)) mod 33));
      v_free := 0;
      v_start := (-1);
      for v_sector := 0 to (640 - 1) do begin
        if (v_occupied[v_sector] = 0) then begin
          Inc(v_free);
          if (v_free = v_span) then begin
            v_start := ((v_sector - v_span) + 1);
            Break;
          end;
        end else begin
          v_free := 0;
        end;
      end;
      if (v_start >= 0) then begin
        v_origins[v_handle] := v_start;
        v_lengths[v_handle] := v_span;
        for v_sector := v_start to ((v_start + v_span) - 1) do begin
          v_occupied[v_sector] := 1;
        end;
      end;
      v_digest := (((((v_digest * 31) + (7 * (v_start + 1))) + (13 * v_span)) + v_handle) mod 16777213);
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
