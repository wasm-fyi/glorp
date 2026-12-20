library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_features: array[0..2303] of LongInt;
  v_prediction: array[0..383] of LongInt;
  v_residual: array[0..383] of LongInt;
  v_targets: array[0..383] of LongInt;
  v_bins: array[0..31] of LongInt;
  v_counts: array[0..31] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_partition: LongInt;
  v_row: LongInt;
  v_feature: LongInt;
  v_temperature: LongInt;
  v_inventory: LongInt;
  v_season: LongInt;
  v_round: LongInt;
  v_allResidual: LongInt;
  v_bestGain: LongInt;
  v_bestColumn: LongInt;
  v_bestBoundary: LongInt;
  v_lowUpdate: LongInt;
  v_highUpdate: LongInt;
  v_bucket: LongInt;
  v_lowResidual: LongInt;
  v_lowCount: LongInt;
  v_threshold: LongInt;
  v_highCount: LongInt;
  v_highResidual: LongInt;
  v_score: LongInt;
  generated_0: LongInt;
begin
  FillChar(v_features, SizeOf(v_features), 0);
  FillChar(v_prediction, SizeOf(v_prediction), 0);
  FillChar(v_residual, SizeOf(v_residual), 0);
  FillChar(v_targets, SizeOf(v_targets), 0);
  FillChar(v_bins, SizeOf(v_bins), 0);
  FillChar(v_counts, SizeOf(v_counts), 0);
  v_digest := 17;
  for v_partition := 0 to (23 - 1) do begin
    for v_row := 0 to (384 - 1) do begin
      v_prediction[v_row] := 0;
      for v_feature := 0 to (6 - 1) do begin
        v_features[((v_row * 6) + v_feature)] := (((((v_row * (17 + (v_feature * 12))) + ((v_row div (29 + (v_feature * 3))) * 13)) + (v_partition * 31)) + (v_feature * 7)) mod 32);
      end;
      v_temperature := v_features[((v_row * 6) + 2)];
      v_inventory := v_features[((v_row * 6) + 4)];
      v_season := v_features[((v_row * 6) + 5)];
      v_targets[v_row] := (((((2 * v_temperature) + (3 * v_inventory)) + v_season) + (((v_row * 51) + (v_partition * 13)) mod 23)) - 11);
    end;
    for v_round := 0 to (28 - 1) do begin
      v_allResidual := 0;
      for v_row := 0 to (384 - 1) do begin
        v_residual[v_row] := (v_targets[v_row] - v_prediction[v_row]);
        v_allResidual := (v_allResidual + v_residual[v_row]);
      end;
      v_bestGain := (-1);
      v_bestColumn := 0;
      v_bestBoundary := 0;
      v_lowUpdate := 0;
      v_highUpdate := 0;
      for v_feature := 0 to (6 - 1) do begin
        for v_bucket := 0 to (32 - 1) do begin
          v_bins[v_bucket] := 0;
          v_counts[v_bucket] := 0;
        end;
        for v_row := 0 to (384 - 1) do begin
          v_bucket := v_features[((v_row * 6) + v_feature)];
          v_bins[v_bucket] := (v_bins[v_bucket] + v_residual[v_row]);
          Inc(v_counts[v_bucket]);
        end;
        v_lowResidual := 0;
        v_lowCount := 0;
        for v_threshold := 0 to (31 - 1) do begin
          v_lowResidual := (v_lowResidual + v_bins[v_threshold]);
          v_lowCount := (v_lowCount + v_counts[v_threshold]);
          v_highCount := (384 - v_lowCount);
          if ((v_lowCount >= 12) and (v_highCount >= 12)) then begin
            v_highResidual := (v_allResidual - v_lowResidual);
            v_score := (((v_lowResidual * v_lowResidual) div (v_lowCount + 7)) + ((v_highResidual * v_highResidual) div (v_highCount + 7)));
            if (v_score > v_bestGain) then begin
              v_bestGain := v_score;
              v_bestColumn := v_feature;
              v_bestBoundary := v_threshold;
              v_lowUpdate := (v_lowResidual div ((2 * v_lowCount) + 7));
              v_highUpdate := (v_highResidual div ((2 * v_highCount) + 7));
            end;
          end;
        end;
      end;
      for v_row := 0 to (384 - 1) do begin
        if (v_features[((v_row * 6) + v_bestColumn)] <= v_bestBoundary) then begin
          generated_0 := v_lowUpdate;
        end else begin
          generated_0 := v_highUpdate;
        end;
        v_prediction[v_row] := (v_prediction[v_row] + generated_0);
      end;
      v_digest := (((((v_digest * 31) + (v_bestGain mod 2119)) + (v_bestColumn * 71)) + v_bestBoundary) mod 16777213);
    end;
    for v_row := 0 to (384 - 1) do begin
      v_digest := ((((v_digest * 31) + 101) + v_prediction[v_row]) mod 16777213);
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
