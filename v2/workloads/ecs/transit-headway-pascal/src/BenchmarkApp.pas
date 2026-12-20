library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_waiting: array[0..287] of LongInt;
  v_release: array[0..287] of LongInt;
  v_stop: array[0..383] of LongInt;
  v_travel: array[0..383] of LongInt;
  v_riders: array[0..383] of LongInt;
  v_revenue: array[0..383] of LongInt;

function v_lesser(v_first: LongInt; v_second: LongInt): LongInt; forward;
function v_benchmark: LongInt; cdecl; forward;

function v_lesser(v_first: LongInt; v_second: LongInt): LongInt;
var
  generated_0: LongInt;
begin
  if (v_first < v_second) then begin
    generated_0 := v_first;
  end else begin
    generated_0 := v_second;
  end;
  Exit(generated_0);
end;

function v_benchmark: LongInt; cdecl;
var
  v_station: LongInt;
  v_train: LongInt;
  v_checksum: LongInt;
  v_tick: LongInt;
  v_phase: LongInt;
  v_line: LongInt;
  v_capacity: LongInt;
  v_alighting: LongInt;
  v_boarding: LongInt;
begin
  FillChar(v_waiting, SizeOf(v_waiting), 0);
  FillChar(v_release, SizeOf(v_release), 0);
  FillChar(v_stop, SizeOf(v_stop), 0);
  FillChar(v_travel, SizeOf(v_travel), 0);
  FillChar(v_riders, SizeOf(v_riders), 0);
  FillChar(v_revenue, SizeOf(v_revenue), 0);
  for v_station := 0 to (288 - 1) do begin
    v_waiting[v_station] := 0;
    v_release[v_station] := 0;
  end;
  for v_train := 0 to (384 - 1) do begin
    v_stop[v_train] := ((v_train div 12) mod 24);
    v_travel[v_train] := ((7 * v_train) mod 19);
    v_riders[v_train] := (v_train mod 43);
    v_revenue[v_train] := 0;
  end;
  v_checksum := 17;
  for v_tick := 0 to (72 - 1) do begin
    v_phase := 17;
    for v_station := 0 to (288 - 1) do begin
      v_waiting[v_station] := (v_waiting[v_station] + ((((17 * v_station) + (31 * v_tick)) + (13 * (v_tick div 7))) mod 19));
    end;
    for v_train := 0 to (384 - 1) do begin
      v_line := (v_train mod 12);
      v_station := ((24 * v_line) + v_stop[v_train]);
      v_capacity := (43 + (v_train mod 35));
      if (v_travel[v_train] > 0) then begin
        Dec(v_travel[v_train]);
      end else begin
        if (v_tick >= v_release[v_station]) then begin
          v_alighting := v_lesser(v_riders[v_train], ((((11 * v_tick) + (17 * v_stop[v_train])) + v_riders[v_train]) mod 21));
          v_riders[v_train] := (v_riders[v_train] - v_alighting);
          v_boarding := v_lesser((v_capacity - v_riders[v_train]), v_waiting[v_station]);
          v_riders[v_train] := (v_riders[v_train] + v_boarding);
          v_revenue[v_train] := (v_revenue[v_train] + (v_boarding * (2 + (v_line mod 4))));
          v_waiting[v_station] := (v_waiting[v_station] - v_boarding);
          v_release[v_station] := ((v_tick + 1) + (v_boarding div 17));
          v_travel[v_train] := ((2 + (((19 * v_station) + v_line) mod 9)) + (v_boarding div 12));
          v_stop[v_train] := ((v_stop[v_train] + 1) mod 24);
        end;
      end;
      v_phase := ((((((31 * v_phase) + (7 * v_riders[v_train])) + v_revenue[v_train]) + (13 * v_stop[v_train])) + v_travel[v_train]) mod 16777213);
    end;
    for v_station := 0 to (288 - 1) do begin
      v_phase := (((31 * v_phase) + v_waiting[v_station]) mod 16777213);
    end;
    v_checksum := (((31 * v_checksum) + v_phase) mod 16777213);
  end;
  Exit(v_checksum);
end;

exports v_benchmark name 'benchmark';

begin
end.
