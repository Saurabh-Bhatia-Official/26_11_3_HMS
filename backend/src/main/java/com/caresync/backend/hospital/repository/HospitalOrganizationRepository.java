package com.caresync.backend.hospital.repository;

import com.caresync.backend.hospital.entity.HospitalOrganization;
import jakarta.persistence.LockModeType;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Lock;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

import java.util.List;
import java.util.Optional;
import java.util.UUID;

public interface HospitalOrganizationRepository extends JpaRepository<HospitalOrganization, UUID> {
    List<HospitalOrganization> findAllByOrderByOrganizationNameAscIdAsc();

    @Query("select case when count(o) > 0 then true else false end from HospitalOrganization o where upper(trim(o.organizationName)) = :normalizedName")
    boolean existsByNormalizedName(@Param("normalizedName") String normalizedName);

    @Query("select o from HospitalOrganization o where upper(trim(o.organizationName)) = :normalizedName")
    List<HospitalOrganization> findByNormalizedName(@Param("normalizedName") String normalizedName);

    @Lock(LockModeType.PESSIMISTIC_WRITE)
    @Query("select o from HospitalOrganization o where o.id = :organizationId")
    Optional<HospitalOrganization> findByIdForUpdate(@Param("organizationId") UUID organizationId);
}
