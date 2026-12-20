library BenchmarkApp;

{$mode objfpc}

var
  v_timestamps: array[0..191] of LongInt;
  v_positions: array[0..191] of LongInt;
  v_tangent: array[0..191] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_shaft, v_tick, v_value, v_point, v_speed, v_left, v_right, v_dtl, v_dtr, v_low, v_high, v_span, v_filtered, v_previous, v_last_slope, v_interval, v_offset, v_t2, v_t3, v_a, v_b, v_c, v_d, v_left_slope, v_right_slope, v_slope, v_acceleration: LongInt;
begin
  FillChar(v_timestamps, SizeOf(v_timestamps), 0);
  FillChar(v_positions, SizeOf(v_positions), 0);
  FillChar(v_tangent, SizeOf(v_tangent), 0);
    v_digest := 17;
    v_shaft := 0;
    while (v_shaft < 36) do begin
      v_tick := 0;
      v_value := 2048;
      v_point := 0;
      while (v_point < 192) do begin
        v_tick := ((v_tick + 4) + ((((v_point * 41) + (v_shaft * 29)) + ((v_point div 17) * 11)) mod 17));
        v_speed := (((((v_point * 17) + (v_shaft * 31)) + ((v_point div 23) * 7)) mod 71) - 30);
        v_value := (v_value + v_speed);
        v_timestamps[v_point] := v_tick;
        v_positions[v_point] := v_value;
        v_tangent[v_point] := 0;
        v_point := (v_point + 1);
      end;
      v_point := 1;
      while (v_point < 191) do begin
        v_left := (v_positions[v_point] - v_positions[(v_point - 1)]);
        v_right := (v_positions[(v_point + 1)] - v_positions[v_point]);
        if ((v_left * v_right) > 0) then begin
          v_dtl := (v_timestamps[v_point] - v_timestamps[(v_point - 1)]);
          v_dtr := (v_timestamps[(v_point + 1)] - v_timestamps[v_point]);
          v_tangent[v_point] := (((v_left + v_right) * 64) div (v_dtl + v_dtr));
          v_low := ((v_left * 64) div v_dtl);
          v_high := ((v_right * 64) div v_dtr);
          if (v_low < 0) then begin
            v_low := (0 - v_low);
          end;
          if (v_high < 0) then begin
            v_high := (0 - v_high);
          end;
          if (v_high < v_low) then begin
            v_low := v_high;
          end;
          if (v_tangent[v_point] > (2 * v_low)) then begin
            v_tangent[v_point] := (2 * v_low);
          end;
          if (v_tangent[v_point] < (0 - (2 * v_low))) then begin
            v_tangent[v_point] := (0 - (2 * v_low));
          end;
        end;
        v_point := (v_point + 1);
      end;
      v_span := 0;
      v_filtered := v_positions[0];
      v_previous := v_positions[0];
      v_last_slope := 0;
      v_tick := v_timestamps[0];
      while (v_tick < v_timestamps[191]) do begin
        while (v_timestamps[(v_span + 1)] <= v_tick) do begin
          v_span := (v_span + 1);
        end;
        v_interval := (v_timestamps[(v_span + 1)] - v_timestamps[v_span]);
        v_offset := (((v_tick - v_timestamps[v_span]) * 64) div v_interval);
        v_t2 := ((v_offset * v_offset) div 64);
        v_t3 := ((v_t2 * v_offset) div 64);
        v_a := (((2 * v_t3) - (3 * v_t2)) + 64);
        v_b := ((v_t3 - (2 * v_t2)) + v_offset);
        v_c := ((3 * v_t2) - (2 * v_t3));
        v_d := (v_t3 - v_t2);
        v_left_slope := ((v_tangent[v_span] * v_interval) div 64);
        v_right_slope := ((v_tangent[(v_span + 1)] * v_interval) div 64);
        v_value := (((((v_a * v_positions[v_span]) + (v_b * v_left_slope)) + (v_c * v_positions[(v_span + 1)])) + (v_d * v_right_slope)) div 64);
        v_filtered := (((3 * v_filtered) + v_value) div 4);
        v_slope := (v_filtered - v_previous);
        v_acceleration := (v_slope - v_last_slope);
        v_digest := v_mix(v_digest, ((8192 + (v_filtered * 2)) + v_acceleration));
        v_previous := v_filtered;
        v_last_slope := v_slope;
        v_tick := (v_tick + 3);
      end;
      v_shaft := (v_shaft + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
