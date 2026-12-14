package com.caresync.backend.staff.repository;

import com.caresync.backend.staff.entity.StaffMember;
import com.caresync.backend.hospital.entity.Hospital;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;

import java.util.List;
import java.util.Optional;
import java.util.UUID;

public interface StaffRepository extends JpaRepository<StaffMember, Long> {
    @Query("select count(s) from StaffMember s, Hospital h " +
            "where h.id = :hospitalUuid and s.hospitalId = h.hospitalId and s.deleted = false")
    long countDashboardStaffByHospitalUuid(@Param("hospitalUuid") UUID hospitalUuid);

    List<StaffMember> findAllByHospitalIdAndDeletedFalseOrderByNameAsc(Long hospitalId);
    List<StaffMember> findAllByHospitalIdAndRoleAndDeletedFalseOrderByNameAsc(Long hospitalId, String role);
    Optional<StaffMember> findByIdAndHospitalIdAndDeletedFalse(Long id, Long hospitalId);
    Optional<StaffMember> findByUuidAndHospitalIdAndDeletedFalse(String uuid, Long hospitalId);
    Optional<StaffMember> findByUuid(String uuid);
    @Query("select s from StaffMember s left join s.department d " +
            "where s.hospitalId = :hospitalId and s.deleted = false " +
            "and (:query is null or lower(s.name) like concat('%', :query, '%') " +
            "or lower(coalesce(s.email, '')) like concat('%', :query, '%') " +
            "or lower(s.phone) like concat('%', :query, '%') " +
            "or lower(coalesce(s.registrationNumber, '')) like concat('%', :query, '%')) " +
            "and (:role is null or lower(s.role) = :role) " +
            "and (:departmentId is null or d.id = :departmentId) " +
            "and (:active is null or s.active = :active)")
    Page<StaffMember> searchHospitalStaff(@Param("hospitalId") long hospitalId,
                                          @Param("query") String query,
                                          @Param("role") String role,
                                          @Param("departmentId") Long departmentId,
                                          @Param("active") Boolean active,
                                          Pageable pageable);
    long countByHospitalIdAndActiveTrueAndDeletedFalse(Long hospitalId);
}
