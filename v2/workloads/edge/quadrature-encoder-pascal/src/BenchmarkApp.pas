library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_readings: array[0..1535] of LongInt;

function v_gray(v_index: LongInt): LongInt; forward;
function v_phase(v_state: LongInt): LongInt; forward;
function v_benchmark: LongInt; cdecl; forward;

function v_gray(v_index: LongInt): LongInt;
var
  v_value: LongInt;
  generated_0: LongInt;
begin
  v_value := (v_index mod 4);
  if (v_value < 2) then begin
    generated_0 := v_value;
  end else begin
    generated_0 := (5 - v_value);
  end;
  Exit(generated_0);
end;

function v_phase(v_state: LongInt): LongInt;
var
  generated_0: LongInt;
begin
  if (v_state < 2) then begin
    generated_0 := v_state;
  end else begin
    generated_0 := (5 - v_state);
  end;
  Exit(generated_0);
end;

function v_benchmark: LongInt; cdecl;
var
  v_position: LongInt;
  v_tick: LongInt;
  v_observed: LongInt;
  v_previous: LongInt;
  v_count: LongInt;
  v_invalid: LongInt;
  v_digest: LongInt;
  v_next: LongInt;
  v_difference: LongInt;
begin
  FillChar(v_readings, SizeOf(v_readings), 0);
  v_position := 4096;
  for v_tick := 0 to (1536 - 1) do begin
    if ((v_tick mod 93) < 49) then begin
      Inc(v_position);
    end else begin
      Dec(v_position);
    end;
    v_observed := v_position;
    if ((v_tick mod 43) = 11) then begin
      v_observed := (v_observed - 1);
    end else begin
      if ((v_tick mod 107) = 29) then begin
        v_observed := (v_observed + 1);
      end;
    end;
    v_readings[v_tick] := v_gray(v_observed);
  end;
  v_previous := 0;
  v_count := 4096;
  v_invalid := 0;
  v_digest := 17;
  for v_tick := 0 to (1536 - 1) do begin
    v_next := v_phase(v_readings[v_tick]);
    v_difference := (((v_next - v_previous) + 4) mod 4);
    if (v_difference = 1) then begin
      Inc(v_count);
    end else begin
      if (v_difference = 3) then begin
        Dec(v_count);
      end else begin
        if (v_difference = 2) then begin
          Inc(v_invalid);
        end;
      end;
    end;
    if ((v_tick mod 13) = 0) then begin
      v_digest := ((((v_digest * 31) + v_count) + (v_invalid * 3)) mod 16777213);
    end;
    v_previous := v_next;
  end;
  Exit(((((v_digest * 31) + v_count) + (v_invalid * 7)) mod 16777213));
end;

exports v_benchmark name 'benchmark';

begin
end.
