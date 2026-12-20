library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_scan: array[0..9499] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_probe: LongInt;
  v_calibration: LongInt;
  v_sample: LongInt;
  v_regime: LongInt;
  generated_0: LongInt;
  generated_1: LongInt;
  v_offset: LongInt;
  v_upper: LongInt;
  v_lower: LongInt;
  v_last_report: LongInt;
  v_i: LongInt;
  v_deviation: LongInt;
  generated_2: LongInt;
  v_direction: LongInt;
begin
  FillChar(v_scan, SizeOf(v_scan), 0);
  v_digest := 17;
  for v_probe := 0 to (31 - 1) do begin
    v_calibration := (230 + (7 * v_probe));
    for v_sample := 0 to (9500 - 1) do begin
      v_regime := (((v_sample div 313) + (v_probe * 7)) mod 11);
      if (v_regime < 4) then begin
        generated_1 := (12 + (v_probe mod 7));
      end else begin
        if (v_regime < 7) then begin
          generated_0 := (-(11 + (v_probe mod 7)));
        end else begin
          generated_0 := 0;
        end;
        generated_1 := generated_0;
      end;
      v_offset := generated_1;
      v_scan[v_sample] := (((v_calibration + v_offset) + ((((v_sample * 17) + (v_probe * 11)) + ((v_sample div 43) * 13)) mod 23)) - 11);
    end;
    v_upper := 0;
    v_lower := 0;
    v_last_report := (-40);
    for v_i := 0 to (9500 - 1) do begin
      v_deviation := (v_scan[v_i] - v_calibration);
      v_upper := (v_upper + (v_deviation - 4));
      v_lower := (v_lower - (v_deviation + 4));
      if (v_upper < 0) then begin
        v_upper := 0;
      end;
      if (v_lower < 0) then begin
        v_lower := 0;
      end;
      if (((v_i - v_last_report) >= 35) and ((v_upper >= 84) or (v_lower >= 84))) then begin
        if (v_upper > v_lower) then begin
          generated_2 := 1;
        end else begin
          generated_2 := 2;
        end;
        v_direction := generated_2;
        v_digest := (((((v_digest * 31) + (v_i * 3)) + (11 * v_direction)) + ((v_upper + v_lower) mod 17)) mod 16777213);
        v_upper := 0;
        v_lower := 0;
        v_last_report := v_i;
      end;
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
