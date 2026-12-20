library BenchmarkApp;

{$mode objfpc}

var
  v_coordinates_x: array[0..87] of LongInt;
  v_coordinates_y: array[0..87] of LongInt;
  v_distance_map: array[0..7743] of LongInt;
  v_order_ids: array[0..87] of LongInt;
  v_picked: array[0..87] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_wave, v_item, v_other, v_dx, v_dy, v_current, v_pos, v_selected, v_best, v_distance, v_iteration, v_improving, v_left, v_a, v_b, v_right, v_c, v_d, v_old_cost, v_new_cost, v_lo, v_hi, v_swap, v_total: LongInt;
begin
  FillChar(v_coordinates_x, SizeOf(v_coordinates_x), 0);
  FillChar(v_coordinates_y, SizeOf(v_coordinates_y), 0);
  FillChar(v_distance_map, SizeOf(v_distance_map), 0);
  FillChar(v_order_ids, SizeOf(v_order_ids), 0);
  FillChar(v_picked, SizeOf(v_picked), 0);
    v_digest := 17;
    v_wave := 0;
    while (v_wave < 18) do begin
      v_item := 0;
      while (v_item < 88) do begin
        v_coordinates_x[v_item] := ((((v_item * 31) + ((v_item div 9) * 71)) + (v_wave * 17)) mod 171);
        v_coordinates_y[v_item] := ((((v_item * 19) + ((v_item div 11) * 97)) + (v_wave * 31)) mod 147);
        v_picked[v_item] := 0;
        v_item := (v_item + 1);
      end;
      v_item := 0;
      while (v_item < 88) do begin
        v_other := 0;
        while (v_other < 88) do begin
          v_dx := (v_coordinates_x[v_item] - v_coordinates_x[v_other]);
          v_dy := (v_coordinates_y[v_item] - v_coordinates_y[v_other]);
          if (v_dx < 0) then begin
            v_dx := (0 - v_dx);
          end;
          if (v_dy < 0) then begin
            v_dy := (0 - v_dy);
          end;
          v_distance_map[((v_item * 88) + v_other)] := (v_dx + v_dy);
          v_other := (v_other + 1);
        end;
        v_item := (v_item + 1);
      end;
      v_current := 0;
      v_order_ids[0] := v_current;
      v_picked[v_current] := 1;
      v_pos := 1;
      while (v_pos < 88) do begin
        v_selected := 0;
        v_best := 1000;
        v_item := 0;
        while (v_item < 88) do begin
          v_distance := v_distance_map[((v_current * 88) + v_item)];
          if ((v_picked[v_item] = 0) and (v_distance < v_best)) then begin
            v_selected := v_item;
            v_best := v_distance;
          end;
          v_item := (v_item + 1);
        end;
        v_order_ids[v_pos] := v_selected;
        v_picked[v_selected] := 1;
        v_current := v_selected;
        v_pos := (v_pos + 1);
      end;
      v_iteration := 0;
      v_improving := 1;
      while ((v_iteration < 64) and (v_improving > 0)) do begin
        v_improving := 0;
        v_left := 0;
        while ((v_left < 86) and (v_improving = 0)) do begin
          v_a := v_order_ids[v_left];
          v_b := v_order_ids[(v_left + 1)];
          v_right := (v_left + 2);
          while ((v_right < 88) and (v_improving = 0)) do begin
            v_c := v_order_ids[v_right];
            v_d := v_order_ids[((v_right + 1) mod 88)];
            v_old_cost := (v_distance_map[((v_a * 88) + v_b)] + v_distance_map[((v_c * 88) + v_d)]);
            v_new_cost := (v_distance_map[((v_a * 88) + v_c)] + v_distance_map[((v_b * 88) + v_d)]);
            if (v_new_cost < v_old_cost) then begin
              v_lo := (v_left + 1);
              v_hi := v_right;
              while (v_lo < v_hi) do begin
                v_swap := v_order_ids[v_lo];
                v_order_ids[v_lo] := v_order_ids[v_hi];
                v_order_ids[v_hi] := v_swap;
                v_lo := (v_lo + 1);
                v_hi := (v_hi - 1);
              end;
              v_improving := 1;
            end;
            v_right := (v_right + 1);
          end;
          v_left := (v_left + 1);
        end;
        v_iteration := (v_iteration + 1);
      end;
      v_pos := 0;
      v_total := 0;
      while (v_pos < 88) do begin
        v_a := v_order_ids[v_pos];
        v_b := v_order_ids[((v_pos + 1) mod 88)];
        v_total := (v_total + v_distance_map[((v_a * 88) + v_b)]);
        v_digest := v_mix(v_digest, v_a);
        v_pos := (v_pos + 1);
      end;
      v_digest := v_mix(v_digest, v_total);
      v_wave := (v_wave + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
