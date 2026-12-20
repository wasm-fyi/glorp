library BenchmarkApp;

{$mode objfpc}

var
  v_coordinates_y: array[0..511] of LongInt;
  v_selected: array[0..511] of LongInt;
  v_stack_left: array[0..511] of LongInt;
  v_stack_right: array[0..511] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_survey, v_point, v_phase, v_depth, v_tolerance, v_left, v_right, v_dy, v_dx, v_scale, v_furthest, v_error_value, v_vertical, v_cross: LongInt;
begin
  FillChar(v_coordinates_y, SizeOf(v_coordinates_y), 0);
  FillChar(v_selected, SizeOf(v_selected), 0);
  FillChar(v_stack_left, SizeOf(v_stack_left), 0);
  FillChar(v_stack_right, SizeOf(v_stack_right), 0);
    v_digest := 17;
    v_survey := 0;
    while (v_survey < 42) do begin
      v_point := 0;
      while (v_point < 512) do begin
        v_phase := ((v_point * (3 + (v_survey mod 5))) mod 190);
        if (v_phase >= 95) then begin
          v_phase := (190 - v_phase);
        end;
        v_coordinates_y[v_point] := ((v_phase * (2 + ((v_point div 113) mod 3))) + (((v_point * 19) + (v_survey * 23)) mod 27));
        v_selected[v_point] := 0;
        v_point := (v_point + 1);
      end;
      v_selected[0] := 1;
      v_selected[511] := 1;
      v_stack_left[0] := 0;
      v_stack_right[0] := 511;
      v_depth := 1;
      v_tolerance := (4 + (v_survey mod 14));
      while (v_depth > 0) do begin
        v_depth := (v_depth - 1);
        v_left := v_stack_left[v_depth];
        v_right := v_stack_right[v_depth];
        v_dy := (v_coordinates_y[v_right] - v_coordinates_y[v_left]);
        v_dx := (v_right - v_left);
        v_scale := (v_dx + v_dy);
        if (v_dy < 0) then begin
          v_scale := (v_dx - v_dy);
        end;
        v_furthest := 0;
        v_error_value := (v_scale * v_tolerance);
        v_point := (v_left + 1);
        while (v_point < v_right) do begin
          v_vertical := (v_coordinates_y[v_point] - v_coordinates_y[v_left]);
          v_cross := ((v_vertical * v_dx) - ((v_point - v_left) * v_dy));
          if (v_cross < 0) then begin
            v_cross := (0 - v_cross);
          end;
          if (v_cross > v_error_value) then begin
            v_error_value := v_cross;
            v_furthest := v_point;
          end;
          v_point := (v_point + 1);
        end;
        if (v_furthest > 0) then begin
          v_selected[v_furthest] := 1;
          v_stack_left[v_depth] := v_left;
          v_stack_right[v_depth] := v_furthest;
          v_stack_left[(v_depth + 1)] := v_furthest;
          v_stack_right[(v_depth + 1)] := v_right;
          v_depth := (v_depth + 2);
        end;
      end;
      v_point := 0;
      while (v_point < 512) do begin
        if (v_selected[v_point] = 1) then begin
          v_digest := v_mix(v_digest, v_point);
          v_digest := v_mix(v_digest, v_coordinates_y[v_point]);
        end;
        v_point := (v_point + 1);
      end;
      v_survey := (v_survey + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
