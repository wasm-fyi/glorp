library BenchmarkApp;

{$mode objfpc}

var
  v_coordinates_x: array[0..1023] of LongInt;
  v_coordinates_y: array[0..1023] of LongInt;
  v_coordinates_z: array[0..1023] of LongInt;
  v_centroid_x: array[0..11] of LongInt;
  v_centroid_y: array[0..11] of LongInt;
  v_centroid_z: array[0..11] of LongInt;
  v_accum_x: array[0..11] of LongInt;
  v_accum_y: array[0..11] of LongInt;
  v_accum_z: array[0..11] of LongInt;
  v_cluster_count: array[0..11] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_survey, v_point, v_motif, v_cluster, v_iteration, v_residual, v_x, v_y, v_z, v_best, v_winner, v_dx, v_dy, v_dz, v_distance, v_count, v_x_sum, v_y_sum, v_z_sum: LongInt;
begin
  FillChar(v_coordinates_x, SizeOf(v_coordinates_x), 0);
  FillChar(v_coordinates_y, SizeOf(v_coordinates_y), 0);
  FillChar(v_coordinates_z, SizeOf(v_coordinates_z), 0);
  FillChar(v_centroid_x, SizeOf(v_centroid_x), 0);
  FillChar(v_centroid_y, SizeOf(v_centroid_y), 0);
  FillChar(v_centroid_z, SizeOf(v_centroid_z), 0);
  FillChar(v_accum_x, SizeOf(v_accum_x), 0);
  FillChar(v_accum_y, SizeOf(v_accum_y), 0);
  FillChar(v_accum_z, SizeOf(v_accum_z), 0);
  FillChar(v_cluster_count, SizeOf(v_cluster_count), 0);
    v_digest := 17;
    v_survey := 0;
    while (v_survey < 22) do begin
      v_point := 0;
      while (v_point < 1024) do begin
        v_motif := (((v_point * 113) + (v_survey * 17)) mod 12);
        v_coordinates_x[v_point] := ((v_motif * 31) + ((((v_point * 97) + ((v_point div 17) * 71)) + (v_survey * 13)) mod 97));
        v_coordinates_y[v_point] := ((v_motif * 23) + ((((v_point * 113) + ((v_point div 13) * 31)) + (v_survey * 37)) mod 113));
        v_coordinates_z[v_point] := ((((v_motif * 29) + ((v_point div 31) * 17)) mod 200) + (((v_point * 29) + (v_survey * 31)) mod 107));
        v_point := (v_point + 1);
      end;
      v_cluster := 0;
      while (v_cluster < 12) do begin
        v_point := (((v_cluster * 59) + (v_survey * 11)) mod 1024);
        v_centroid_x[v_cluster] := v_coordinates_x[v_point];
        v_centroid_y[v_cluster] := v_coordinates_y[v_point];
        v_centroid_z[v_cluster] := v_coordinates_z[v_point];
        v_cluster := (v_cluster + 1);
      end;
      v_iteration := 0;
      while (v_iteration < 14) do begin
        v_cluster := 0;
        while (v_cluster < 12) do begin
          v_accum_x[v_cluster] := 0;
          v_accum_y[v_cluster] := 0;
          v_accum_z[v_cluster] := 0;
          v_cluster_count[v_cluster] := 0;
          v_cluster := (v_cluster + 1);
        end;
        v_residual := 0;
        v_point := 0;
        while (v_point < 1024) do begin
          v_x := v_coordinates_x[v_point];
          v_y := v_coordinates_y[v_point];
          v_z := v_coordinates_z[v_point];
          v_best := 1000000;
          v_winner := 0;
          v_cluster := 0;
          while (v_cluster < 12) do begin
            v_dx := (v_x - v_centroid_x[v_cluster]);
            v_dy := (v_y - v_centroid_y[v_cluster]);
            v_dz := (v_z - v_centroid_z[v_cluster]);
            v_distance := (((v_dx * v_dx) + (v_dy * v_dy)) + (v_dz * v_dz));
            if (v_distance < v_best) then begin
              v_best := v_distance;
              v_winner := v_cluster;
            end;
            v_cluster := (v_cluster + 1);
          end;
          v_accum_x[v_winner] := (v_accum_x[v_winner] + v_x);
          v_accum_y[v_winner] := (v_accum_y[v_winner] + v_y);
          v_accum_z[v_winner] := (v_accum_z[v_winner] + v_z);
          v_cluster_count[v_winner] := (v_cluster_count[v_winner] + 1);
          v_residual := (v_residual + v_best);
          v_point := (v_point + 1);
        end;
        v_cluster := 0;
        while (v_cluster < 12) do begin
          v_count := v_cluster_count[v_cluster];
          if (v_count > 0) then begin
            v_x_sum := v_accum_x[v_cluster];
            v_y_sum := v_accum_y[v_cluster];
            v_z_sum := v_accum_z[v_cluster];
            v_centroid_x[v_cluster] := (v_x_sum div v_count);
            v_centroid_y[v_cluster] := (v_y_sum div v_count);
            v_centroid_z[v_cluster] := (v_z_sum div v_count);
          end;
          v_cluster := (v_cluster + 1);
        end;
        v_digest := v_mix(v_digest, v_residual);
        v_iteration := (v_iteration + 1);
      end;
      v_cluster := 0;
      while (v_cluster < 12) do begin
        v_digest := v_mix(v_digest, (((v_centroid_x[v_cluster] * 11) + (v_centroid_y[v_cluster] * 17)) + (v_centroid_z[v_cluster] * 23)));
        v_digest := v_mix(v_digest, v_cluster_count[v_cluster]);
        v_cluster := (v_cluster + 1);
      end;
      v_survey := (v_survey + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
