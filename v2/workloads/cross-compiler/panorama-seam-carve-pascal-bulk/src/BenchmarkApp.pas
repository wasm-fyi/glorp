library BenchmarkApp;

{$mode objfpc}

var
  v_pixels: array[0..5119] of LongInt;
  v_costs: array[0..5119] of LongInt;
  v_parents: array[0..5119] of LongInt;
  v_seam: array[0..63] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_frame, v_y, v_x, v_width, v_p, v_l, v_r, v_u, v_d, v_gx, v_gy, v_energy, v_parent, v_best, v_candidate: LongInt;
begin
  FillChar(v_pixels, SizeOf(v_pixels), 0);
  FillChar(v_costs, SizeOf(v_costs), 0);
  FillChar(v_parents, SizeOf(v_parents), 0);
  FillChar(v_seam, SizeOf(v_seam), 0);
    v_digest := 17;
    v_frame := 0;
    while (v_frame < 8) do begin
      v_y := 0;
      while (v_y < 64) do begin
        v_x := 0;
        while (v_x < 80) do begin
          v_pixels[((v_y * 80) + v_x)] := ((((((v_x * v_x) + (v_y * 31)) + ((v_x * v_y) * 3)) + (((v_x div 11) * (v_y div 9)) * 17)) + (v_frame * (101 + v_x))) mod 256);
          v_x := (v_x + 1);
        end;
        v_y := (v_y + 1);
      end;
      v_width := 80;
      while (v_width > 74) do begin
        v_y := 0;
        while (v_y < 64) do begin
          v_x := 0;
          while (v_x < v_width) do begin
            v_p := ((v_y * 80) + v_x);
            v_l := v_p;
            v_r := v_p;
            v_u := v_p;
            v_d := v_p;
            if (v_x > 0) then begin
              v_l := (v_p - 1);
            end;
            if ((v_x + 1) < v_width) then begin
              v_r := (v_p + 1);
            end;
            if (v_y > 0) then begin
              v_u := (v_p - 80);
            end;
            if (v_y < 63) then begin
              v_d := (v_p + 80);
            end;
            v_gx := (v_pixels[v_r] - v_pixels[v_l]);
            v_gy := (v_pixels[v_d] - v_pixels[v_u]);
            v_energy := ((v_gx * v_gx) + (v_gy * v_gy));
            v_parent := v_x;
            if (v_y > 0) then begin
              if (v_x > 0) then begin
                v_parent := (v_x - 1);
              end;
              if (v_costs[v_u] < v_costs[(((v_y * 80) - 80) + v_parent)]) then begin
                v_parent := v_x;
              end;
              if ((v_x + 1) < v_width) then begin
                if (v_costs[(v_u + 1)] < v_costs[(((v_y * 80) - 80) + v_parent)]) then begin
                  v_parent := (v_x + 1);
                end;
              end;
              v_energy := (v_energy + v_costs[(((v_y * 80) - 80) + v_parent)]);
            end;
            v_costs[v_p] := v_energy;
            v_parents[v_p] := v_parent;
            v_x := (v_x + 1);
          end;
          v_y := (v_y + 1);
        end;
        v_best := 0;
        v_candidate := 1;
        while (v_candidate < v_width) do begin
          if (v_costs[(5040 + v_candidate)] < v_costs[(5040 + v_best)]) then begin
            v_best := v_candidate;
          end;
          v_candidate := (v_candidate + 1);
        end;
        v_digest := v_mix(v_digest, (v_costs[(5040 + v_best)] mod 16777213));
        v_y := 64;
        while (v_y > 0) do begin
          v_y := (v_y - 1);
          v_seam[v_y] := v_best;
          v_best := v_parents[((v_y * 80) + v_best)];
        end;
        v_y := 0;
        while (v_y < 64) do begin
          v_x := v_seam[v_y];
          v_digest := v_mix(v_digest, v_x);
          while ((v_x + 1) < v_width) do begin
            v_pixels[((v_y * 80) + v_x)] := v_pixels[(((v_y * 80) + v_x) + 1)];
            v_x := (v_x + 1);
          end;
          v_y := (v_y + 1);
        end;
        v_width := (v_width - 1);
      end;
      v_y := 0;
      while (v_y < 64) do begin
        v_x := 0;
        while (v_x < v_width) do begin
          v_digest := v_mix(v_digest, v_pixels[((v_y * 80) + v_x)]);
          v_x := (v_x + 1);
        end;
        v_y := (v_y + 1);
      end;
      v_frame := (v_frame + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
