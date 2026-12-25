package com.caresync.backend.hospital.repository;

import com.caresync.backend.hospital.entity.Hospital;
import com.caresync.backend.hospital.entity.HospitalStatus;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Lock;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;
import jakarta.persistence.LockModeType;

import java.util.List;
import java.util.Optional;
import java.util.UUID;

public interface HospitalRepository extends JpaRepository<Hospital, UUID> {
    List<Hospital> findAllByStatusOrderByNameAsc(HospitalStatus status);
    Page<Hospital> findAllByStatusOrderByNameAscIdAsc(HospitalStatus status, Pageable pageable);
    Page<Hospital> findAllByOrderByNameAscIdAsc(Pageable pageable);
    long countByStatus(HospitalStatus status);
    List<Hospital> findTop10ByOrderByCreatedAtDesc();

    @Query("select h from Hospital h "
            + "where (:status is null or h.status = :status) "
            + "and (:query is null "
            + "     or lower(h.name) like :query "
            + "     or lower(coalesce(h.email, '')) like :query "
            + "     or cast(h.hospitalId as string) like :query "
            + "     or lower(h.code) like :query) "
            + "order by h.name asc, h.id asc")
    Page<Hospital> searchForPlatform(@Param("status") HospitalStatus status,
                                     @Param("query") String query,
                                     Pageable pageable);
    Optional<Hospital> findByHospitalIdAndStatus(Long hospitalId, HospitalStatus status);
    Optional<Hospital> findByHospitalId(Long hospitalId);
    boolean existsByHospitalId(Long hospitalId);
    boolean existsByOrganizationIdAndCodeIgnoreCase(UUID organizationId, String code);

    @Query("select case when count(h) > 0 then true else false end from Hospital h "
            + "where h.organizationId = :organizationId "
            + "and upper(trim(h.name)) = :normalizedName "
            + "and ((:normalizedEmail is null and h.email is null) or upper(trim(h.email)) = :normalizedEmail) "
            + "and ((:normalizedPhone is null and h.phone is null) or trim(h.phone) = :normalizedPhone)")
    boolean existsDuplicateHospitalInOrganization(@Param("organizationId") UUID organizationId,
                                                  @Param("normalizedName") String normalizedName,
                                                  @Param("normalizedEmail") String normalizedEmail,
                                                  @Param("normalizedPhone") String normalizedPhone);

    @Query("select case when count(h) > 0 then true else false end from Hospital h "
            + "where upper(trim(h.email)) = :normalizedEmail "
            + "and trim(h.phone) = :normalizedPhone")
    boolean existsByNormalizedEmailAndPhone(@Param("normalizedEmail") String normalizedEmail,
                                            @Param("normalizedPhone") String normalizedPhone);

    @Lock(LockModeType.PESSIMISTIC_WRITE)
    @Query("select h from Hospital h where h.id = :hospitalUuid")
    Optional<Hospital> findByIdForUpdate(@Param("hospitalUuid") UUID hospitalUuid);

    @Lock(LockModeType.PESSIMISTIC_WRITE)
    @Query("select h from Hospital h where h.hospitalId = :hospitalId")
    Optional<Hospital> findByHospitalIdForUpdate(@Param("hospitalId") long hospitalId);
}
