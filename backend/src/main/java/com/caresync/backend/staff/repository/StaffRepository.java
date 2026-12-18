package com.caresync.backend.staff.repository;

import com.caresync.backend.staff.entity.StaffMember;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.JpaSpecificationExecutor;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

import java.util.List;
import java.util.Optional;
import java.util.UUID;

public interface StaffRepository extends JpaRepository<StaffMember, Long>, JpaSpecificationExecutor<StaffMember> {
    @Query("select count(s) from StaffMember s, Hospital h " +
            "where h.id = :hospitalUuid and s.hospitalId = h.hospitalId and s.deleted = false")
    long countDashboardStaffByHospitalUuid(@Param("hospitalUuid") UUID hospitalUuid);

    List<StaffMember> findAllByHospitalIdAndDeletedFalseOrderByNameAsc(Long hospitalId);
    List<StaffMember> findAllByHospitalIdAndRoleAndDeletedFalseOrderByNameAsc(Long hospitalId, String role);
    Optional<StaffMember> findByIdAndHospitalIdAndDeletedFalse(Long id, Long hospitalId);
    Optional<StaffMember> findByUuidAndHospitalIdAndDeletedFalse(String uuid, Long hospitalId);
    Optional<StaffMember> findByUuid(String uuid);
    long countByHospitalIdAndActiveTrueAndDeletedFalse(Long hospitalId);
}
