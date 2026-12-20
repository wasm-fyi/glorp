library BenchmarkApp;

{$mode objfpc}

var
  v_min_x: array[0..511] of LongInt;
  v_max_x: array[0..511] of LongInt;
  v_min_y: array[0..511] of LongInt;
  v_max_y: array[0..511] of LongInt;
  v_pending: array[0..511] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_scene, v_item, v_sector_x, v_sector_y, v_x, v_y, v_node_id, v_left, v_right, v_ray_id, v_slope, v_hits, v_hit_ids, v_depth, v_start_x, v_stop_x, v_at_start, v_at_stop, v_bottom, v_top: LongInt;
begin
  FillChar(v_min_x, SizeOf(v_min_x), 0);
  FillChar(v_max_x, SizeOf(v_max_x), 0);
  FillChar(v_min_y, SizeOf(v_min_y), 0);
  FillChar(v_max_y, SizeOf(v_max_y), 0);
  FillChar(v_pending, SizeOf(v_pending), 0);
    v_digest := 17;
    v_scene := 0;
    while (v_scene < 26) do begin
      v_item := 0;
      while (v_item < 256) do begin
        v_sector_x := ((v_item div 16) mod 4);
        v_sector_y := ((v_item div 64) mod 4);
        v_x := ((v_sector_x * 128) + (((v_item * 97) + (v_scene * 71)) mod 113));
        v_y := ((v_sector_y * 128) + (((v_item * 71) + (v_scene * 97)) mod 113));
        v_min_x[(256 + v_item)] := v_x;
        v_min_y[(256 + v_item)] := v_y;
        v_max_x[(256 + v_item)] := ((v_x + 4) + (((v_item * 43) + (v_scene * 17)) mod 29));
        v_max_y[(256 + v_item)] := ((v_y + 4) + (((v_item * 37) + (v_scene * 23)) mod 25));
        v_item := (v_item + 1);
      end;
      v_node_id := 255;
      while (v_node_id > 0) do begin
        v_left := (2 * v_node_id);
        v_right := (v_left + 1);
        v_min_x[v_node_id] := v_min_x[v_left];
        v_min_y[v_node_id] := v_min_y[v_left];
        v_max_x[v_node_id] := v_max_x[v_left];
        v_max_y[v_node_id] := v_max_y[v_left];
        if (v_min_x[v_right] < v_min_x[v_node_id]) then begin
          v_min_x[v_node_id] := v_min_x[v_right];
        end;
        if (v_min_y[v_right] < v_min_y[v_node_id]) then begin
          v_min_y[v_node_id] := v_min_y[v_right];
        end;
        if (v_max_x[v_right] > v_max_x[v_node_id]) then begin
          v_max_x[v_node_id] := v_max_x[v_right];
        end;
        if (v_max_y[v_right] > v_max_y[v_node_id]) then begin
          v_max_y[v_node_id] := v_max_y[v_right];
        end;
        v_node_id := (v_node_id - 1);
      end;
      v_ray_id := 0;
      while (v_ray_id < 320) do begin
        v_x := (((v_ray_id * 29) + (v_scene * 47)) mod 99);
        v_y := ((((v_ray_id * 31) + (v_scene * 67)) + ((v_ray_id div 17) * 13)) mod 512);
        v_slope := ((((v_ray_id * 53) + (v_scene * 23)) mod 145) - 72);
        v_hits := 0;
        v_hit_ids := 0;
        v_pending[0] := 1;
        v_depth := 1;
        while (v_depth > 0) do begin
          v_depth := (v_depth - 1);
          v_node_id := v_pending[v_depth];
          v_start_x := v_min_x[v_node_id];
          v_stop_x := v_max_x[v_node_id];
          if (v_x > v_start_x) then begin
            v_start_x := v_x;
          end;
          if (v_start_x <= v_stop_x) then begin
            v_at_start := ((64 * v_y) + (v_slope * (v_start_x - v_x)));
            v_at_stop := ((64 * v_y) + (v_slope * (v_stop_x - v_x)));
            v_bottom := v_at_start;
            v_top := v_at_stop;
            if (v_at_start > v_at_stop) then begin
              v_bottom := v_at_stop;
              v_top := v_at_start;
            end;
            if ((v_top >= (64 * v_min_y[v_node_id])) and (v_bottom <= (64 * v_max_y[v_node_id]))) then begin
              if (v_node_id >= 256) then begin
                v_hits := (v_hits + 1);
                v_hit_ids := ((v_hit_ids + v_node_id) - 255);
              end else begin
                v_pending[v_depth] := ((2 * v_node_id) + 1);
                v_pending[(v_depth + 1)] := (2 * v_node_id);
                v_depth := (v_depth + 2);
              end;
            end;
          end;
        end;
        v_digest := v_mix(v_digest, v_hits);
        v_digest := v_mix(v_digest, v_hit_ids);
        v_ray_id := (v_ray_id + 1);
      end;
      v_scene := (v_scene + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
