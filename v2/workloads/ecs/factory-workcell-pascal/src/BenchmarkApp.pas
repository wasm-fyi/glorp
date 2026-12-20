library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_heat: array[0..1023] of LongInt;
  v_remaining: array[0..1023] of LongInt;
  v_defects: array[0..1023] of LongInt;
  v_completed: array[0..1023] of LongInt;
  v_queued: array[0..63] of LongInt;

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
  v_queue: LongInt;
  v_cell: LongInt;
  v_checksum: LongInt;
  v_tick: LongInt;
  v_phase: LongInt;
  v_produced: LongInt;
  v_faults: LongInt;
begin
  FillChar(v_heat, SizeOf(v_heat), 0);
  FillChar(v_remaining, SizeOf(v_remaining), 0);
  FillChar(v_defects, SizeOf(v_defects), 0);
  FillChar(v_completed, SizeOf(v_completed), 0);
  FillChar(v_queued, SizeOf(v_queued), 0);
  for v_queue := 0 to (64 - 1) do begin
    v_queued[v_queue] := 0;
  end;
  for v_cell := 0 to (1024 - 1) do begin
    v_heat[v_cell] := (v_cell mod 31);
    v_remaining[v_cell] := (v_cell mod 53);
    v_completed[v_cell] := 0;
    v_defects[v_cell] := 0;
  end;
  v_checksum := 17;
  for v_tick := 0 to (72 - 1) do begin
    for v_queue := 0 to (64 - 1) do begin
      v_queued[v_queue] := (v_queued[v_queue] + (((31 * v_queue) + (17 * v_tick)) mod 109));
    end;
    v_phase := 17;
    for v_cell := 0 to (1024 - 1) do begin
      v_queue := (v_cell mod 64);
      if (v_heat[v_cell] >= 90) then begin
        v_heat[v_cell] := (v_heat[v_cell] - 18);
      end else begin
        if (v_remaining[v_cell] = 0) then begin
          v_remaining[v_cell] := v_lesser(v_queued[v_queue], (12 + (((17 * v_queue) + v_tick) mod 31)));
          v_queued[v_queue] := (v_queued[v_queue] - v_remaining[v_cell]);
        end;
        v_produced := v_lesser(v_remaining[v_cell], (1 + ((7 * v_cell) mod 13)));
        v_remaining[v_cell] := (v_remaining[v_cell] - v_produced);
        if (v_produced > 0) then begin
          v_heat[v_cell] := (v_heat[v_cell] + (v_produced + 2));
          v_faults := ((((3 * v_heat[v_cell]) + (11 * v_tick)) + v_queue) mod (v_produced + 1));
          if (v_heat[v_cell] < 50) then begin
            v_faults := (v_faults div 4);
          end;
          v_defects[v_cell] := (v_defects[v_cell] + v_faults);
          v_completed[v_cell] := (v_completed[v_cell] + (v_produced - v_faults));
          v_queued[((v_queue + 17) mod 64)] := (v_queued[((v_queue + 17) mod 64)] + v_faults);
        end else begin
          v_heat[v_cell] := (v_heat[v_cell] div 2);
        end;
      end;
      v_phase := ((((((31 * v_phase) + v_remaining[v_cell]) + (3 * v_completed[v_cell])) + (11 * v_defects[v_cell])) + (7 * v_heat[v_cell])) mod 16777213);
    end;
    for v_queue := 0 to (64 - 1) do begin
      v_phase := (((31 * v_phase) + v_queued[v_queue]) mod 16777213);
    end;
    v_checksum := (((31 * v_checksum) + v_phase) mod 16777213);
  end;
  Exit(v_checksum);
end;

exports v_benchmark name 'benchmark';

begin
end.
