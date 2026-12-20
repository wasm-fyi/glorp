program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Scans phased-array range spectra with rolling guard-cell CFAR estimates and local peak consolidation.

  integer function benchmark() result(result_value)
    integer :: spectral(0:575)
    integer :: prefix_sum(0:576)
    integer :: digest, sweep, beam, bucket, energy, peak, offset, in_cluster, cluster_peak, cluster_energy, window_sum, signal_bin
    digest = 17
    sweep = 0
    do while (sweep < 32)
      beam = 0
      do while (beam < 70)
        prefix_sum(0) = 0
        bucket = 0
        do while (bucket < 576)
          energy = (12 + mod((((bucket * 131) + (beam * 71)) + (((bucket / 17) * sweep) * 13)), 83))
          peak = (mod(((beam * 29) + (sweep * 43)), 539) + 15)
          offset = (bucket - peak)
          if (offset < 0) then
            offset = (0 - offset)
          end if
          if (offset < 8) then
            energy = ((energy + 340) - (offset * 26))
          end if
          if (mod((((bucket * 19) + (beam * 17)) + (sweep * 13)), 113) < 3) then
            energy = (energy + 72)
          end if
          spectral(bucket) = energy
          prefix_sum((bucket + 1)) = (prefix_sum(bucket) + energy)
          bucket = (bucket + 1)
        end do
        bucket = 15
        in_cluster = 0
        cluster_peak = 0
        cluster_energy = 0
        do while (bucket < 561)
          window_sum = (prefix_sum((bucket - 2)) - prefix_sum((bucket - 15)))
          window_sum = ((window_sum + prefix_sum((bucket + 16))) - prefix_sum((bucket + 3)))
          energy = spectral(bucket)
          signal_bin = 0
          if ((energy * 26) > (window_sum * 3)) then
            signal_bin = 1
            if ((in_cluster == 0) .or. (energy > cluster_energy)) then
              cluster_peak = bucket
              cluster_energy = energy
            end if
            in_cluster = 1
          end if
          if ((signal_bin == 0) .and. (in_cluster == 1)) then
            digest = mix(digest, cluster_peak)
            digest = mix(digest, cluster_energy)
            in_cluster = 0
          end if
          bucket = (bucket + 1)
        end do
        if (in_cluster == 1) then
          digest = mix(digest, cluster_peak)
          digest = mix(digest, cluster_energy)
        end if
        digest = mix(digest, beam)
        beam = (beam + 1)
      end do
      sweep = (sweep + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
