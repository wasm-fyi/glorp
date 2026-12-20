library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_correction: array[0..87] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_calibration: LongInt;
  v_temp: LongInt;
  v_effort: LongInt;
  v_observation: LongInt;
  v_effort_coordinate: LongInt;
  v_temp_coordinate: LongInt;
  v_column: LongInt;
  v_row: LongInt;
  v_fx: LongInt;
  v_fy: LongInt;
  v_index: LongInt;
  v_low: LongInt;
  v_high: LongInt;
  v_adjustment: LongInt;
  v_nominal: LongInt;
begin
  FillChar(v_correction, SizeOf(v_correction), 0);
  v_digest := 17;
  for v_calibration := 0 to (28 - 1) do begin
    for v_temp := 0 to (8 - 1) do begin
      for v_effort := 0 to (11 - 1) do begin
        v_correction[((v_temp * 11) + v_effort)] := (((((v_temp * 17) + ((v_effort * v_effort) * 9)) + (v_calibration * 7)) mod 255) - 91);
      end;
    end;
    for v_observation := 0 to (3900 - 1) do begin
      v_effort_coordinate := (((v_observation * 137) + ((v_observation div 21) * 17)) mod 640);
      v_temp_coordinate := ((((v_observation * 23) + (v_calibration * 17)) + ((v_observation div 17) * 3)) mod 448);
      v_column := (v_effort_coordinate div 64);
      v_row := (v_temp_coordinate div 64);
      v_fx := (v_effort_coordinate mod 64);
      v_fy := (v_temp_coordinate mod 64);
      v_index := ((v_row * 11) + v_column);
      v_low := ((v_correction[v_index] * (64 - v_fx)) + (v_correction[(v_index + 1)] * v_fx));
      v_high := ((v_correction[(v_index + 11)] * (64 - v_fx)) + (v_correction[(v_index + 12)] * v_fx));
      v_adjustment := (((v_low * (64 - v_fy)) + (v_high * v_fy)) div 4096);
      v_nominal := (((v_effort_coordinate * 21) div 64) + 47);
      v_digest := (((((v_digest * 31) + v_nominal) + v_adjustment) + 111) mod 16777213);
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
