library BenchmarkApp;

{$mode objfpc}

var
  v_depth: array[0..2303] of LongInt;
  v_materials: array[0..2303] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_render_id, v_cell, v_triangle, v_x0, v_x1, v_x2, v_y0, v_y1, v_y2, v_z0, v_z1, v_z2, v_right, v_bottom, v_area, v_direction, v_y, v_x, v_test_x, v_test_y, v_w0, v_w1, v_w2, v_estimated: LongInt;
begin
  FillChar(v_depth, SizeOf(v_depth), 0);
  FillChar(v_materials, SizeOf(v_materials), 0);
    v_digest := 17;
    v_render_id := 0;
    while (v_render_id < 16) do begin
      v_cell := 0;
      while (v_cell < 2304) do begin
        v_depth[v_cell] := 65536;
        v_materials[v_cell] := 0;
        v_cell := (v_cell + 1);
      end;
      v_triangle := 0;
      while (v_triangle < 160) do begin
        v_x0 := (((v_triangle * 97) + (v_render_id * 59)) mod 190);
        v_x1 := ((v_x0 + 3) + (((v_triangle * 31) + (v_render_id * 17)) mod 34));
        v_x2 := (v_x0 + (((v_triangle * 71) + (v_render_id * 19)) mod 37));
        v_y0 := (((v_triangle * 43) + (v_render_id * 71)) mod 190);
        v_y1 := (v_y0 + (((v_triangle * 83) + (v_render_id * 13)) mod 39));
        v_y2 := ((v_y0 + 3) + (((v_triangle * 59) + (v_render_id * 29)) mod 32));
        v_z0 := (32 + (((v_triangle * 71) + (v_render_id * 31)) mod 919));
        v_z1 := (32 + (((v_triangle * 59) + (v_render_id * 53)) mod 919));
        v_z2 := (32 + (((v_triangle * 131) + (v_render_id * 13)) mod 919));
        v_right := v_x1;
        if (v_x2 > v_right) then begin
          v_right := v_x2;
        end;
        v_bottom := v_y1;
        if (v_y2 > v_bottom) then begin
          v_bottom := v_y2;
        end;
        v_area := (((v_x1 - v_x0) * (v_y2 - v_y0)) - ((v_y1 - v_y0) * (v_x2 - v_x0)));
        if (v_area <> 0) then begin
          v_direction := 1;
          if (v_area < 0) then begin
            v_area := (0 - v_area);
            v_direction := (-1);
          end;
          v_y := (v_y0 div 4);
          while ((v_y < 48) and (((v_y * 4) + 2) <= v_bottom)) do begin
            v_x := (v_x0 div 4);
            while ((v_x < 48) and (((v_x * 4) + 2) <= v_right)) do begin
              v_test_x := ((v_x * 4) + 2);
              v_test_y := ((v_y * 4) + 2);
              v_w0 := ((((v_x2 - v_x1) * (v_test_y - v_y1)) - ((v_y2 - v_y1) * (v_test_x - v_x1))) * v_direction);
              v_w1 := ((((v_x0 - v_x2) * (v_test_y - v_y2)) - ((v_y0 - v_y2) * (v_test_x - v_x2))) * v_direction);
              v_w2 := ((v_area - v_w0) - v_w1);
              if ((v_w0 >= 0) and (v_w1 >= 0) and (v_w2 >= 0)) then begin
                v_cell := ((v_y * 48) + v_x);
                v_estimated := ((((v_w0 * v_z0) + (v_w1 * v_z1)) + (v_w2 * v_z2)) div v_area);
                if (v_estimated < v_depth[v_cell]) then begin
                  v_depth[v_cell] := v_estimated;
                  v_materials[v_cell] := (1 + (((v_triangle * 31) + (v_render_id * 17)) mod 79));
                end;
              end;
              v_x := (v_x + 1);
            end;
            v_y := (v_y + 1);
          end;
        end;
        v_triangle := (v_triangle + 1);
      end;
      v_cell := 0;
      while (v_cell < 2304) do begin
        if (v_materials[v_cell] > 0) then begin
          v_digest := v_mix(v_digest, v_cell);
          v_digest := v_mix(v_digest, ((v_materials[v_cell] * 1024) + v_depth[v_cell]));
        end;
        v_cell := (v_cell + 1);
      end;
      v_render_id := (v_render_id + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
