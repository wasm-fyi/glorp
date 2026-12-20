library BenchmarkApp;

{$mode objfpc}

var
  v_delta_x: array[0..287] of LongInt;
  v_delta_y: array[0..287] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_frame, v_original_x, v_original_y, v_i, v_nx, v_ny, v_trial, v_inlier_best, v_cost_best, v_pick_x, v_pick_y, v_candidate, v_x, v_y, v_count, v_cost, v_dx, v_dy, v_error_value, v_sum_x, v_sum_y, v_center_x, v_center_y: LongInt;
begin
  FillChar(v_delta_x, SizeOf(v_delta_x), 0);
  FillChar(v_delta_y, SizeOf(v_delta_y), 0);
    v_digest := 17;
    v_frame := 0;
    while (v_frame < 34) do begin
      v_original_x := ((((v_frame * 17) + 41) mod 73) - 36);
      v_original_y := ((((v_frame * 19) + 71) mod 85) - 42);
      v_i := 0;
      while (v_i < 288) do begin
        v_nx := (((((v_i * 37) + (v_frame * 31)) + ((v_i div 17) * 19)) mod 11) - 5);
        v_ny := (((((v_i * 47) + (v_frame * 43)) + ((v_i div 19) * 31)) mod 13) - 6);
        if ((((v_i * 71) + (v_frame * 13)) mod 97) < 27) then begin
          v_nx := ((((v_i * 71) + (v_frame * 13)) mod 119) - 59);
          v_ny := ((((v_i * 37) + (v_frame * 73)) mod 139) - 69);
        end;
        v_delta_x[v_i] := (v_original_x + v_nx);
        v_delta_y[v_i] := (v_original_y + v_ny);
        v_i := (v_i + 1);
      end;
      v_trial := 0;
      v_inlier_best := 0;
      v_cost_best := 10000000;
      v_pick_x := 0;
      v_pick_y := 0;
      while (v_trial < 80) do begin
        v_candidate := (((v_trial * 71) + (v_frame * 31)) mod 288);
        v_x := v_delta_x[v_candidate];
        v_y := v_delta_y[v_candidate];
        v_count := 0;
        v_cost := 0;
        v_i := 0;
        while (v_i < 288) do begin
          v_dx := (v_delta_x[v_i] - v_x);
          v_dy := (v_delta_y[v_i] - v_y);
          v_error_value := ((v_dx * v_dx) + (v_dy * v_dy));
          if (v_error_value <= 113) then begin
            v_count := (v_count + 1);
            v_cost := (v_cost + v_error_value);
          end;
          v_i := (v_i + 1);
        end;
        if ((v_count > v_inlier_best) or ((v_count = v_inlier_best) and (v_cost < v_cost_best))) then begin
          v_inlier_best := v_count;
          v_cost_best := v_cost;
          v_pick_x := v_x;
          v_pick_y := v_y;
        end;
        v_trial := (v_trial + 1);
      end;
      v_sum_x := 0;
      v_sum_y := 0;
      v_i := 0;
      while (v_i < 288) do begin
        v_x := v_delta_x[v_i];
        v_y := v_delta_y[v_i];
        v_dx := (v_x - v_pick_x);
        v_dy := (v_y - v_pick_y);
        if (((v_dx * v_dx) + (v_dy * v_dy)) <= 113) then begin
          v_sum_x := (v_sum_x + v_x);
          v_sum_y := (v_sum_y + v_y);
        end;
        v_i := (v_i + 1);
      end;
      v_center_x := (v_sum_x div v_inlier_best);
      v_center_y := (v_sum_y div v_inlier_best);
      v_digest := v_mix(v_digest, (v_center_x + 1024));
      v_digest := v_mix(v_digest, (v_center_y + 1024));
      v_digest := v_mix(v_digest, v_inlier_best);
      v_digest := v_mix(v_digest, v_cost_best);
      v_frame := (v_frame + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
