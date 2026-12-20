library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_stored: array[0..1535] of LongInt;
  v_capacity: array[0..1535] of LongInt;
  v_overflow: array[0..1535] of LongInt;
  v_exported: array[0..1535] of LongInt;
  v_receipts: array[0..1535] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_basin: LongInt;
  v_checksum: LongInt;
  v_tick: LongInt;
  v_rain: LongInt;
  v_water: LongInt;
  v_spill: LongInt;
  v_release: LongInt;
  v_digest: LongInt;
begin
  FillChar(v_stored, SizeOf(v_stored), 0);
  FillChar(v_capacity, SizeOf(v_capacity), 0);
  FillChar(v_overflow, SizeOf(v_overflow), 0);
  FillChar(v_exported, SizeOf(v_exported), 0);
  FillChar(v_receipts, SizeOf(v_receipts), 0);
  for v_basin := 0 to (1536 - 1) do begin
    v_stored[v_basin] := (14 + ((v_basin * 11) mod 95));
    v_capacity[v_basin] := (130 + ((v_basin * 17) mod 113));
    v_overflow[v_basin] := 0;
    v_exported[v_basin] := 0;
  end;
  v_checksum := 17;
  for v_tick := 0 to (72 - 1) do begin
    for v_basin := 0 to (1536 - 1) do begin
      v_receipts[v_basin] := 0;
    end;
    for v_basin := 0 to (1536 - 1) do begin
      v_rain := ((((13 * v_tick) + (19 * v_basin)) + (7 * (v_basin div 17))) mod 41);
      v_water := ((v_stored[v_basin] + v_rain) - ((v_basin + v_tick) mod 5));
      if (v_water < 0) then begin
        v_water := 0;
      end;
      v_spill := (v_water - v_capacity[v_basin]);
      if (v_spill < 0) then begin
        v_spill := 0;
      end;
      v_overflow[v_basin] := (v_overflow[v_basin] + v_spill);
      v_release := v_spill;
      if (v_water > (v_capacity[v_basin] div 2)) then begin
        v_release := (v_release + ((8 + (v_basin mod 19)) + (v_basin mod 9)));
      end;
      v_stored[v_basin] := (v_water - v_release);
      if ((v_basin mod 23) = 0) then begin
        v_exported[v_basin] := (v_exported[v_basin] + v_release);
      end else begin
        v_receipts[(((29 * v_basin) + 17) mod 1536)] := (v_receipts[(((29 * v_basin) + 17) mod 1536)] + v_release);
      end;
    end;
    v_digest := (17 + v_tick);
    for v_basin := 0 to (1536 - 1) do begin
      v_stored[v_basin] := (v_stored[v_basin] + v_receipts[v_basin]);
      v_digest := (((((31 * v_digest) + (5 * v_stored[v_basin])) + (7 * v_exported[v_basin])) + (3 * v_overflow[v_basin])) mod 16777213);
    end;
    v_checksum := (((31 * v_checksum) + v_digest) mod 16777213);
  end;
  Exit(v_checksum);
end;

exports v_benchmark name 'benchmark';

begin
end.
