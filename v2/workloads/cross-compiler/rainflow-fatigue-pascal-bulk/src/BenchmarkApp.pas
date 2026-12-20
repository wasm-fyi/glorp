library BenchmarkApp;

{$mode objfpc}

var
  v_extrema: array[0..3071] of LongInt;
  v_cycle_histogram: array[0..143] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_sensor, v_bucket, v_count, v_direction, v_prev, v_sample, v_phase, v_reading, v_following, v_reversal, v_more, v_left, v_middle, v_right, v_i, v_partial: LongInt;
begin
  FillChar(v_extrema, SizeOf(v_extrema), 0);
  FillChar(v_cycle_histogram, SizeOf(v_cycle_histogram), 0);
    v_digest := 17;
    v_sensor := 0;
    while (v_sensor < 32) do begin
      v_bucket := 0;
      while (v_bucket < 144) do begin
        v_cycle_histogram[v_bucket] := 0;
        v_bucket := (v_bucket + 1);
      end;
      v_count := 0;
      v_direction := 0;
      v_prev := 0;
      v_sample := 0;
      while (v_sample < 3072) do begin
        v_phase := ((v_sample * (3 + (v_sensor mod 5))) mod 190);
        if (v_phase > 95) then begin
          v_phase := (190 - v_phase);
        end;
        v_reading := ((768 + (v_phase * (5 + ((v_sample div 317) mod 5)))) + (((v_sample * 19) + (v_sensor * 71)) mod 143));
        v_following := 0;
        if (v_reading > v_prev) then begin
          v_following := 1;
        end else if (v_reading < v_prev) then begin
          v_following := 2;
        end;
        v_reversal := 0;
        if (v_sample = 0) then begin
          v_reversal := 1;
          v_following := 0;
          v_prev := v_reading;
        end else if ((v_direction <> 0) and (v_following <> 0) and (v_direction <> v_following)) then begin
          v_reversal := 1;
        end;
        if (v_reversal > 0) then begin
          v_extrema[v_count] := v_prev;
          v_count := (v_count + 1);
          v_more := 1;
          while ((v_count >= 4) and (v_more > 0)) do begin
            v_left := (v_extrema[(v_count - 3)] - v_extrema[(v_count - 4)]);
            v_middle := (v_extrema[(v_count - 2)] - v_extrema[(v_count - 3)]);
            v_right := (v_extrema[(v_count - 1)] - v_extrema[(v_count - 2)]);
            if (v_left < 0) then begin
              v_left := (0 - v_left);
            end;
            if (v_middle < 0) then begin
              v_middle := (0 - v_middle);
            end;
            if (v_right < 0) then begin
              v_right := (0 - v_right);
            end;
            if ((v_middle <= v_left) and (v_middle <= v_right)) then begin
              v_bucket := (v_middle div 8);
              v_cycle_histogram[v_bucket] := (v_cycle_histogram[v_bucket] + 2);
              v_extrema[(v_count - 3)] := v_extrema[(v_count - 1)];
              v_count := (v_count - 2);
            end else begin
              v_more := 0;
            end;
          end;
        end;
        if (v_following > 0) then begin
          v_direction := v_following;
        end;
        v_prev := v_reading;
        v_sample := (v_sample + 1);
      end;
      if (v_prev <> v_extrema[(v_count - 1)]) then begin
        v_extrema[v_count] := v_prev;
        v_count := (v_count + 1);
      end;
      v_i := 1;
      while (v_i < v_count) do begin
        v_partial := (v_extrema[v_i] - v_extrema[(v_i - 1)]);
        if (v_partial < 0) then begin
          v_partial := (0 - v_partial);
        end;
        v_bucket := (v_partial div 8);
        v_cycle_histogram[v_bucket] := (v_cycle_histogram[v_bucket] + 1);
        v_i := (v_i + 1);
      end;
      v_bucket := 0;
      while (v_bucket < 144) do begin
        v_digest := v_mix(v_digest, v_cycle_histogram[v_bucket]);
        v_bucket := (v_bucket + 1);
      end;
      v_sensor := (v_sensor + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
