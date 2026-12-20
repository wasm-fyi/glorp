library BenchmarkApp;

{$mode objfpc}

var
  v_voxels: array[0..13823] of LongInt;
  v_accessible: array[0..13823] of LongInt;
  v_queue: array[0..13823] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_part, v_cell, v_x, v_y, v_z, v_ax, v_ay, v_az, v_radius, v_shell, v_read_index, v_write_index, v_sides, v_direction, v_neighbor, v_enclosed: LongInt;
begin
  FillChar(v_voxels, SizeOf(v_voxels), 0);
  FillChar(v_accessible, SizeOf(v_accessible), 0);
  FillChar(v_queue, SizeOf(v_queue), 0);
    v_digest := 17;
    v_part := 0;
    while (v_part < 24) do begin
      v_cell := 0;
      while (v_cell < 13824) do begin
        v_x := (v_cell mod 24);
        v_y := ((v_cell div 24) mod 24);
        v_z := (v_cell div 576);
        v_ax := (v_x - 11);
        v_ay := (v_y - 11);
        v_az := (v_z - 11);
        v_radius := (((v_ax * v_ax) + (v_ay * v_ay)) + (v_az * v_az));
        v_shell := 0;
        if ((v_radius >= (31 + (v_part mod 11))) and (v_radius < (88 + (v_part mod 21)))) then begin
          v_shell := 1;
        end;
        if (((((((v_x * 31) + (v_y * 19)) + (v_z * 37)) + (v_part * 13)) mod 97) < 5) and (v_radius < 133)) then begin
          v_shell := 1;
        end;
        if ((((v_x + v_part) mod 7) = 0) and (((v_y + (2 * v_part)) mod 5) = 0)) then begin
          v_shell := 0;
        end;
        v_voxels[v_cell] := v_shell;
        v_accessible[v_cell] := 0;
        v_cell := (v_cell + 1);
      end;
      v_read_index := 0;
      v_write_index := 1;
      v_accessible[0] := 1;
      v_queue[0] := 0;
      v_sides := 0;
      while (v_read_index < v_write_index) do begin
        v_cell := v_queue[v_read_index];
        v_x := (v_cell mod 24);
        v_y := ((v_cell div 24) mod 24);
        v_z := (v_cell div 576);
        v_direction := 0;
        while (v_direction < 6) do begin
          v_neighbor := v_cell;
          if ((v_direction = 0) and (v_x > 0)) then begin
            v_neighbor := (v_cell - 1);
          end else if ((v_direction = 1) and (v_x < 23)) then begin
            v_neighbor := (v_cell + 1);
          end else if ((v_direction = 2) and (v_y > 0)) then begin
            v_neighbor := (v_cell - 24);
          end else if ((v_direction = 3) and (v_y < 23)) then begin
            v_neighbor := (v_cell + 24);
          end else if ((v_direction = 4) and (v_z > 0)) then begin
            v_neighbor := (v_cell - 576);
          end else if ((v_direction = 5) and (v_z < 23)) then begin
            v_neighbor := (v_cell + 576);
          end;
          if (v_voxels[v_neighbor] = 1) then begin
            v_sides := (v_sides + 1);
          end else if (v_accessible[v_neighbor] = 0) then begin
            v_accessible[v_neighbor] := 1;
            v_queue[v_write_index] := v_neighbor;
            v_write_index := (v_write_index + 1);
          end;
          v_direction := (v_direction + 1);
        end;
        v_read_index := (v_read_index + 1);
      end;
      v_enclosed := 0;
      v_cell := 0;
      while (v_cell < 13824) do begin
        if ((v_voxels[v_cell] = 0) and (v_accessible[v_cell] = 0)) then begin
          v_enclosed := (v_enclosed + 1);
        end;
        v_cell := (v_cell + 1);
      end;
      v_digest := v_mix(v_digest, v_sides);
      v_digest := v_mix(v_digest, v_write_index);
      v_digest := v_mix(v_digest, v_enclosed);
      v_part := (v_part + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
