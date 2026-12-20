program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Refines three-dimensional point clusters with fixed-point Lloyd iterations and stable empty-cluster handling.

  integer function benchmark() result(result_value)
    integer :: coordinates_x(0:1023)
    integer :: coordinates_y(0:1023)
    integer :: coordinates_z(0:1023)
    integer :: centroid_x(0:11)
    integer :: centroid_y(0:11)
    integer :: centroid_z(0:11)
    integer :: accum_x(0:11)
    integer :: accum_y(0:11)
    integer :: accum_z(0:11)
    integer :: cluster_count(0:11)
    integer :: digest, survey, point, motif, cluster, iteration, residual, x, y, z, best, winner, dx, dy, dz, distance, count, x_sum, y_sum, z_sum
    digest = 17
    survey = 0
    do while (survey < 22)
      point = 0
      do while (point < 1024)
        motif = mod(((point * 113) + (survey * 17)), 12)
        coordinates_x(point) = ((motif * 31) + mod((((point * 97) + ((point / 17) * 71)) + (survey * 13)), 97))
        coordinates_y(point) = ((motif * 23) + mod((((point * 113) + ((point / 13) * 31)) + (survey * 37)), 113))
        coordinates_z(point) = (mod(((motif * 29) + ((point / 31) * 17)), 200) + mod(((point * 29) + (survey * 31)), 107))
        point = (point + 1)
      end do
      cluster = 0
      do while (cluster < 12)
        point = mod(((cluster * 59) + (survey * 11)), 1024)
        centroid_x(cluster) = coordinates_x(point)
        centroid_y(cluster) = coordinates_y(point)
        centroid_z(cluster) = coordinates_z(point)
        cluster = (cluster + 1)
      end do
      iteration = 0
      do while (iteration < 14)
        cluster = 0
        do while (cluster < 12)
          accum_x(cluster) = 0
          accum_y(cluster) = 0
          accum_z(cluster) = 0
          cluster_count(cluster) = 0
          cluster = (cluster + 1)
        end do
        residual = 0
        point = 0
        do while (point < 1024)
          x = coordinates_x(point)
          y = coordinates_y(point)
          z = coordinates_z(point)
          best = 1000000
          winner = 0
          cluster = 0
          do while (cluster < 12)
            dx = (x - centroid_x(cluster))
            dy = (y - centroid_y(cluster))
            dz = (z - centroid_z(cluster))
            distance = (((dx * dx) + (dy * dy)) + (dz * dz))
            if (distance < best) then
              best = distance
              winner = cluster
            end if
            cluster = (cluster + 1)
          end do
          accum_x(winner) = (accum_x(winner) + x)
          accum_y(winner) = (accum_y(winner) + y)
          accum_z(winner) = (accum_z(winner) + z)
          cluster_count(winner) = (cluster_count(winner) + 1)
          residual = (residual + best)
          point = (point + 1)
        end do
        cluster = 0
        do while (cluster < 12)
          count = cluster_count(cluster)
          if (count > 0) then
            x_sum = accum_x(cluster)
            y_sum = accum_y(cluster)
            z_sum = accum_z(cluster)
            centroid_x(cluster) = (x_sum / count)
            centroid_y(cluster) = (y_sum / count)
            centroid_z(cluster) = (z_sum / count)
          end if
          cluster = (cluster + 1)
        end do
        digest = mix(digest, residual)
        iteration = (iteration + 1)
      end do
      cluster = 0
      do while (cluster < 12)
        digest = mix(digest, (((centroid_x(cluster) * 11) + (centroid_y(cluster) * 17)) + (centroid_z(cluster) * 23)))
        digest = mix(digest, cluster_count(cluster))
        cluster = (cluster + 1)
      end do
      survey = (survey + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
