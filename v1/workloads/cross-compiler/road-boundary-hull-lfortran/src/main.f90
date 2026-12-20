program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Constructs convex parcel boundaries using an integer monotone-chain hull over bucket-sorted survey points.

  integer function benchmark() result(result_value)
    integer :: x_values(0:767)
    integer :: y_values(0:767)
    integer :: bucket_head(0:1023)
    integer :: bucket_next(0:768)
    integer :: hull_stack(0:1535)
    integer :: digest, parcel, x, point, candidate, used, pass_id, c, threshold, i, dropping, a, b, turn, area2, current, successor
    digest = 17
    parcel = 0
    do while (parcel < 26)
      x = 0
      do while (x < 1024)
        bucket_head(x) = 0
        x = (x + 1)
      end do
      point = 1
      do while (point <= 768)
        x = mod(((point * 89) + (parcel * 31)), 1024)
        bucket_next(point) = bucket_head(x)
        bucket_head(x) = point
        point = (point + 1)
      end do
      x = 0
      point = 0
      do while (x < 1024)
        candidate = bucket_head(x)
        if (candidate > 0) then
          x_values(point) = x
          y_values(point) = mod((((candidate * 83) + ((candidate / 17) * 59)) + (parcel * 23)), 1024)
          point = (point + 1)
        end if
        x = (x + 1)
      end do
      used = 0
      pass_id = 0
      do while (pass_id < 2)
        c = 0
        threshold = used
        do while (c < point)
          i = c
          if (pass_id > 0) then
            i = ((point - c) - 1)
          end if
          dropping = 1
          do while ((used >= (threshold + 2)) .and. (dropping > 0))
            a = hull_stack((used - 2))
            b = hull_stack((used - 1))
            turn = (((x_values(b) - x_values(a)) * (y_values(i) - y_values(a))) - ((y_values(b) - y_values(a)) * (x_values(i) - x_values(a))))
            if (turn <= 0) then
              used = (used - 1)
            else
              dropping = 0
            end if
          end do
          hull_stack(used) = i
          used = (used + 1)
          c = (c + 1)
        end do
        used = (used - 1)
        pass_id = (pass_id + 1)
      end do
      i = 0
      area2 = 0
      do while (i < used)
        current = hull_stack(i)
        successor = hull_stack(mod((i + 1), used))
        area2 = ((area2 + (x_values(current) * y_values(successor))) - (y_values(current) * x_values(successor)))
        i = (i + 1)
      end do
      digest = mix(digest, used)
      digest = mix(digest, area2)
      parcel = (parcel + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
