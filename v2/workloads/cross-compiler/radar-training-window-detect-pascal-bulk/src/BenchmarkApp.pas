library BenchmarkApp;

{$mode objfpc}

var
  v_spectral: array[0..575] of LongInt;
  v_prefix_sum: array[0..576] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_sweep, v_beam, v_bucket, v_energy, v_peak, v_offset, v_in_cluster, v_cluster_peak, v_cluster_energy, v_window_sum, v_signal_bin: LongInt;
begin
  FillChar(v_spectral, SizeOf(v_spectral), 0);
  FillChar(v_prefix_sum, SizeOf(v_prefix_sum), 0);
    v_digest := 17;
    v_sweep := 0;
    while (v_sweep < 32) do begin
      v_beam := 0;
      while (v_beam < 70) do begin
        v_prefix_sum[0] := 0;
        v_bucket := 0;
        while (v_bucket < 576) do begin
          v_energy := (12 + ((((v_bucket * 131) + (v_beam * 71)) + (((v_bucket div 17) * v_sweep) * 13)) mod 83));
          v_peak := ((((v_beam * 29) + (v_sweep * 43)) mod 539) + 15);
          v_offset := (v_bucket - v_peak);
          if (v_offset < 0) then begin
            v_offset := (0 - v_offset);
          end;
          if (v_offset < 8) then begin
            v_energy := ((v_energy + 340) - (v_offset * 26));
          end;
          if (((((v_bucket * 19) + (v_beam * 17)) + (v_sweep * 13)) mod 113) < 3) then begin
            v_energy := (v_energy + 72);
          end;
          v_spectral[v_bucket] := v_energy;
          v_prefix_sum[(v_bucket + 1)] := (v_prefix_sum[v_bucket] + v_energy);
          v_bucket := (v_bucket + 1);
        end;
        v_bucket := 15;
        v_in_cluster := 0;
        v_cluster_peak := 0;
        v_cluster_energy := 0;
        while (v_bucket < 561) do begin
          v_window_sum := (v_prefix_sum[(v_bucket - 2)] - v_prefix_sum[(v_bucket - 15)]);
          v_window_sum := ((v_window_sum + v_prefix_sum[(v_bucket + 16)]) - v_prefix_sum[(v_bucket + 3)]);
          v_energy := v_spectral[v_bucket];
          v_signal_bin := 0;
          if ((v_energy * 26) > (v_window_sum * 3)) then begin
            v_signal_bin := 1;
            if ((v_in_cluster = 0) or (v_energy > v_cluster_energy)) then begin
              v_cluster_peak := v_bucket;
              v_cluster_energy := v_energy;
            end;
            v_in_cluster := 1;
          end;
          if ((v_signal_bin = 0) and (v_in_cluster = 1)) then begin
            v_digest := v_mix(v_digest, v_cluster_peak);
            v_digest := v_mix(v_digest, v_cluster_energy);
            v_in_cluster := 0;
          end;
          v_bucket := (v_bucket + 1);
        end;
        if (v_in_cluster = 1) then begin
          v_digest := v_mix(v_digest, v_cluster_peak);
          v_digest := v_mix(v_digest, v_cluster_energy);
        end;
        v_digest := v_mix(v_digest, v_beam);
        v_beam := (v_beam + 1);
      end;
      v_sweep := (v_sweep + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
