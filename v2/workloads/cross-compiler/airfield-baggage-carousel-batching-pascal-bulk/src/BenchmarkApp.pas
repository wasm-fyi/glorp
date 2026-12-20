library BenchmarkApp;

{$mode objfpc}

var
  v_bags: array[0..84] of LongInt;
  v_exchanges: array[0..84] of LongInt;
  v_failures: array[0..84] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_schedule, v_line_id, v_flight, v_candidate, v_load_size, v_exit_line: LongInt;
begin
  FillChar(v_bags, SizeOf(v_bags), 0);
  FillChar(v_exchanges, SizeOf(v_exchanges), 0);
  FillChar(v_failures, SizeOf(v_failures), 0);
    v_digest := 17;
    v_schedule := 0;
    while (v_schedule < 31) do begin
      v_line_id := 0;
      while (v_line_id < 85) do begin
        v_bags[v_line_id] := 0;
        v_exchanges[v_line_id] := 0;
        v_failures[v_line_id] := 0;
        v_line_id := (v_line_id + 1);
      end;
      v_flight := 0;
      while (v_flight < 1910) do begin
        v_line_id := ((((17 * v_flight) + (5 * (v_flight div 13))) + (v_schedule * 11)) mod 85);
        v_candidate := ((v_line_id + 23) mod 85);
        v_load_size := (7 + (((v_flight * 31) + (v_schedule * 13)) mod 147));
        if (((v_bags[v_line_id] + v_load_size) > 161) and ((v_bags[v_candidate] + v_load_size) <= 161)) then begin
          v_exchanges[v_line_id] := (v_exchanges[v_line_id] + v_load_size);
          v_line_id := v_candidate;
        end;
        if ((v_bags[v_line_id] + v_load_size) > 161) then begin
          v_failures[v_line_id] := (v_failures[v_line_id] + v_load_size);
        end else begin
          v_bags[v_line_id] := (v_bags[v_line_id] + v_load_size);
        end;
        if ((v_flight mod 3) = 2) then begin
          v_exit_line := (((31 * v_flight) + v_schedule) mod 85);
          v_bags[v_exit_line] := (v_bags[v_exit_line] div 3);
        end;
        v_flight := (v_flight + 1);
      end;
      v_line_id := 0;
      while (v_line_id < 85) do begin
        v_digest := v_mix(v_digest, ((v_bags[v_line_id] + (3 * v_exchanges[v_line_id])) + (11 * v_failures[v_line_id])));
        v_line_id := (v_line_id + 1);
      end;
      v_schedule := (v_schedule + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
