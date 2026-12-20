library BenchmarkApp;

{$mode objfpc}

var
  v_x_values: array[0..767] of LongInt;
  v_y_values: array[0..767] of LongInt;
  v_bucket_head: array[0..1023] of LongInt;
  v_bucket_next: array[0..768] of LongInt;
  v_hull_stack: array[0..1535] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_parcel, v_x, v_point, v_candidate, v_used, v_pass_id, v_c, v_threshold, v_i, v_dropping, v_a, v_b, v_turn, v_area2, v_current, v_successor: LongInt;
begin
  FillChar(v_x_values, SizeOf(v_x_values), 0);
  FillChar(v_y_values, SizeOf(v_y_values), 0);
  FillChar(v_bucket_head, SizeOf(v_bucket_head), 0);
  FillChar(v_bucket_next, SizeOf(v_bucket_next), 0);
  FillChar(v_hull_stack, SizeOf(v_hull_stack), 0);
    v_digest := 17;
    v_parcel := 0;
    while (v_parcel < 26) do begin
      v_x := 0;
      while (v_x < 1024) do begin
        v_bucket_head[v_x] := 0;
        v_x := (v_x + 1);
      end;
      v_point := 1;
      while (v_point <= 768) do begin
        v_x := (((v_point * 89) + (v_parcel * 31)) mod 1024);
        v_bucket_next[v_point] := v_bucket_head[v_x];
        v_bucket_head[v_x] := v_point;
        v_point := (v_point + 1);
      end;
      v_x := 0;
      v_point := 0;
      while (v_x < 1024) do begin
        v_candidate := v_bucket_head[v_x];
        if (v_candidate > 0) then begin
          v_x_values[v_point] := v_x;
          v_y_values[v_point] := ((((v_candidate * 83) + ((v_candidate div 17) * 59)) + (v_parcel * 23)) mod 1024);
          v_point := (v_point + 1);
        end;
        v_x := (v_x + 1);
      end;
      v_used := 0;
      v_pass_id := 0;
      while (v_pass_id < 2) do begin
        v_c := 0;
        v_threshold := v_used;
        while (v_c < v_point) do begin
          v_i := v_c;
          if (v_pass_id > 0) then begin
            v_i := ((v_point - v_c) - 1);
          end;
          v_dropping := 1;
          while ((v_used >= (v_threshold + 2)) and (v_dropping > 0)) do begin
            v_a := v_hull_stack[(v_used - 2)];
            v_b := v_hull_stack[(v_used - 1)];
            v_turn := (((v_x_values[v_b] - v_x_values[v_a]) * (v_y_values[v_i] - v_y_values[v_a])) - ((v_y_values[v_b] - v_y_values[v_a]) * (v_x_values[v_i] - v_x_values[v_a])));
            if (v_turn <= 0) then begin
              v_used := (v_used - 1);
            end else begin
              v_dropping := 0;
            end;
          end;
          v_hull_stack[v_used] := v_i;
          v_used := (v_used + 1);
          v_c := (v_c + 1);
        end;
        v_used := (v_used - 1);
        v_pass_id := (v_pass_id + 1);
      end;
      v_i := 0;
      v_area2 := 0;
      while (v_i < v_used) do begin
        v_current := v_hull_stack[v_i];
        v_successor := v_hull_stack[((v_i + 1) mod v_used)];
        v_area2 := ((v_area2 + (v_x_values[v_current] * v_y_values[v_successor])) - (v_y_values[v_current] * v_x_values[v_successor]));
        v_i := (v_i + 1);
      end;
      v_digest := v_mix(v_digest, v_used);
      v_digest := v_mix(v_digest, v_area2);
      v_parcel := (v_parcel + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
