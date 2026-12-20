library BenchmarkApp;

{$mode objfpc}

var
  v_heights: array[0..1791] of LongInt;
  v_levels: array[0..1791] of LongInt;
  v_heap_cell: array[0..1791] of LongInt;
  v_heap_level: array[0..1791] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_storm, v_used, v_cell, v_x, v_y, v_height, v_slot, v_sorting, v_parent, v_replacement, v_priority, v_child, v_direction, v_neighbor, v_cap: LongInt;
begin
  FillChar(v_heights, SizeOf(v_heights), 0);
  FillChar(v_levels, SizeOf(v_levels), 0);
  FillChar(v_heap_cell, SizeOf(v_heap_cell), 0);
  FillChar(v_heap_level, SizeOf(v_heap_level), 0);
    v_digest := 17;
    v_storm := 0;
    while (v_storm < 16) do begin
      v_used := 0;
      v_cell := 0;
      while (v_cell < 1792) do begin
        v_x := (v_cell mod 56);
        v_y := (v_cell div 56);
        v_height := (30 + ((((v_x * 37) + (v_y * 19)) + (v_storm * 31)) mod 35));
        v_height := (v_height + (((((v_x div 7) * (v_y div 5)) * 19) + (v_storm * 13)) mod 107));
        v_heights[v_cell] := v_height;
        v_levels[v_cell] := 0;
        if ((v_x = 0) or (v_x = 55) or (v_y = 0) or (v_y = 31)) then begin
          v_levels[v_cell] := v_height;
          v_slot := v_used;
          v_sorting := 1;
          while ((v_slot > 0) and (v_sorting > 0)) do begin
            v_parent := ((v_slot - 1) div 2);
            if (v_heap_level[v_parent] > v_height) then begin
              v_heap_level[v_slot] := v_heap_level[v_parent];
              v_heap_cell[v_slot] := v_heap_cell[v_parent];
              v_slot := v_parent;
            end else begin
              v_sorting := 0;
            end;
          end;
          v_heap_level[v_slot] := v_height;
          v_heap_cell[v_slot] := v_cell;
          v_used := (v_used + 1);
        end;
        v_cell := (v_cell + 1);
      end;
      while (v_used > 0) do begin
        v_cell := v_heap_cell[0];
        v_height := v_heap_level[0];
        v_used := (v_used - 1);
        v_replacement := v_heap_cell[v_used];
        v_priority := v_heap_level[v_used];
        v_slot := 0;
        v_sorting := 1;
        while (v_sorting > 0) do begin
          v_child := ((v_slot * 2) + 1);
          if (v_child >= v_used) then begin
            v_sorting := 0;
          end else begin
            if ((v_child + 1) < v_used) then begin
              if (v_heap_level[(v_child + 1)] < v_heap_level[v_child]) then begin
                v_child := (v_child + 1);
              end;
            end;
            if (v_heap_level[v_child] < v_priority) then begin
              v_heap_level[v_slot] := v_heap_level[v_child];
              v_heap_cell[v_slot] := v_heap_cell[v_child];
              v_slot := v_child;
            end else begin
              v_sorting := 0;
            end;
          end;
        end;
        v_heap_level[v_slot] := v_priority;
        v_heap_cell[v_slot] := v_replacement;
        v_direction := 0;
        while (v_direction < 4) do begin
          v_neighbor := v_cell;
          if ((v_direction = 0) and ((v_cell mod 56) > 0)) then begin
            v_neighbor := (v_cell - 1);
          end else if ((v_direction = 1) and ((v_cell mod 56) < 55)) then begin
            v_neighbor := (v_cell + 1);
          end else if ((v_direction = 2) and (v_cell >= 56)) then begin
            v_neighbor := (v_cell - 56);
          end else if ((v_direction = 3) and (v_cell < 1736)) then begin
            v_neighbor := (v_cell + 56);
          end;
          if (v_levels[v_neighbor] = 0) then begin
            v_cap := v_heights[v_neighbor];
            if (v_cap < v_height) then begin
              v_cap := v_height;
            end;
            v_levels[v_neighbor] := v_cap;
            v_slot := v_used;
            v_sorting := 1;
            while ((v_slot > 0) and (v_sorting > 0)) do begin
              v_parent := ((v_slot - 1) div 2);
              if (v_heap_level[v_parent] > v_cap) then begin
                v_heap_level[v_slot] := v_heap_level[v_parent];
                v_heap_cell[v_slot] := v_heap_cell[v_parent];
                v_slot := v_parent;
              end else begin
                v_sorting := 0;
              end;
            end;
            v_heap_level[v_slot] := v_cap;
            v_heap_cell[v_slot] := v_neighbor;
            v_used := (v_used + 1);
          end;
          v_direction := (v_direction + 1);
        end;
      end;
      v_cell := 0;
      while (v_cell < 1792) do begin
        v_digest := v_mix(v_digest, (v_levels[v_cell] - v_heights[v_cell]));
        v_cell := (v_cell + 1);
      end;
      v_storm := (v_storm + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
