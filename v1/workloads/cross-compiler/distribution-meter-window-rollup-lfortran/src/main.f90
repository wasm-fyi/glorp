program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Reduces metered charging sessions into district tariff ledgers and reports interval deltas.

  integer function benchmark() result(result_value)
    integer :: district_energy(0:71)
    integer :: district_revenue(0:71)
    integer :: service_class(0:71)
    integer :: digest, billing_day, district, session, delivered, hour, tariff
    digest = 17
    billing_day = 0
    do while (billing_day < 24)
      district = 0
      do while (district < 72)
        district_energy(district) = 0
        district_revenue(district) = 0
        service_class(district) = 0
        district = (district + 1)
      end do
      session = 0
      do while (session < 4096)
        district = mod((((session * 97) + ((session / 19) * 43)) + (billing_day * 31)), 72)
        delivered = (40 + mod((((session * 97) + ((session / 7) * 137)) + (billing_day * 41)), 931))
        hour = mod(((session * 19) + (billing_day * 17)), 24)
        tariff = (17 + mod(district, 9))
        if ((hour >= 16) .and. (hour < 21)) then
          tariff = (tariff + 11)
        end if
        if (mod((session + (billing_day * 7)), 37) == 0) then
          district_revenue(district) = (district_revenue(district) - (delivered * tariff))
          district_energy(district) = (district_energy(district) - delivered)
        else
          district_revenue(district) = (district_revenue(district) + (delivered * tariff))
          district_energy(district) = (district_energy(district) + delivered)
          service_class(district) = (service_class(district) + 1)
        end if
        session = (session + 1)
      end do
      district = 0
      do while (district < 72)
        digest = mix(digest, (district_energy(district) + 1000000))
        digest = mix(digest, (district_revenue(district) + 3000000))
        digest = mix(digest, service_class(district))
        district = (district + 1)
      end do
      billing_day = (billing_day + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
