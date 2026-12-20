program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Resamples irregular encoder readings using monotone cubic interpolation and tracks acceleration changes.

  integer function benchmark() result(result_value)
    integer :: timestamps(0:191)
    integer :: positions(0:191)
    integer :: tangent(0:191)
    integer :: digest, shaft, tick, value, point, speed, left, right, dtl, dtr, low, high, span, filtered, previous, last_slope, interval, offset, t2, t3, a, b, c, d, left_slope, right_slope, slope, acceleration
    digest = 17
    shaft = 0
    do while (shaft < 36)
      tick = 0
      value = 2048
      point = 0
      do while (point < 192)
        tick = ((tick + 4) + mod((((point * 41) + (shaft * 29)) + ((point / 17) * 11)), 17))
        speed = (mod((((point * 17) + (shaft * 31)) + ((point / 23) * 7)), 71) - 30)
        value = (value + speed)
        timestamps(point) = tick
        positions(point) = value
        tangent(point) = 0
        point = (point + 1)
      end do
      point = 1
      do while (point < 191)
        left = (positions(point) - positions((point - 1)))
        right = (positions((point + 1)) - positions(point))
        if ((left * right) > 0) then
          dtl = (timestamps(point) - timestamps((point - 1)))
          dtr = (timestamps((point + 1)) - timestamps(point))
          tangent(point) = (((left + right) * 64) / (dtl + dtr))
          low = ((left * 64) / dtl)
          high = ((right * 64) / dtr)
          if (low < 0) then
            low = (0 - low)
          end if
          if (high < 0) then
            high = (0 - high)
          end if
          if (high < low) then
            low = high
          end if
          if (tangent(point) > (2 * low)) then
            tangent(point) = (2 * low)
          end if
          if (tangent(point) < (0 - (2 * low))) then
            tangent(point) = (0 - (2 * low))
          end if
        end if
        point = (point + 1)
      end do
      span = 0
      filtered = positions(0)
      previous = positions(0)
      last_slope = 0
      tick = timestamps(0)
      do while (tick < timestamps(191))
        do while (timestamps((span + 1)) <= tick)
          span = (span + 1)
        end do
        interval = (timestamps((span + 1)) - timestamps(span))
        offset = (((tick - timestamps(span)) * 64) / interval)
        t2 = ((offset * offset) / 64)
        t3 = ((t2 * offset) / 64)
        a = (((2 * t3) - (3 * t2)) + 64)
        b = ((t3 - (2 * t2)) + offset)
        c = ((3 * t2) - (2 * t3))
        d = (t3 - t2)
        left_slope = ((tangent(span) * interval) / 64)
        right_slope = ((tangent((span + 1)) * interval) / 64)
        value = (((((a * positions(span)) + (b * left_slope)) + (c * positions((span + 1)))) + (d * right_slope)) / 64)
        filtered = (((3 * filtered) + value) / 4)
        slope = (filtered - previous)
        acceleration = (slope - last_slope)
        digest = mix(digest, ((8192 + (filtered * 2)) + acceleration))
        previous = filtered
        last_slope = slope
        tick = (tick + 3)
      end do
      shaft = (shaft + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
