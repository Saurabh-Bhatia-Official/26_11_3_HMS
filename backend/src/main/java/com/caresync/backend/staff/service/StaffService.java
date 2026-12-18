package com.caresync.backend.staff.service;

import com.caresync.backend.common.AccessContext;
import com.caresync.backend.common.BusinessException;
import com.caresync.backend.common.dto.PaginationRequest;
import com.caresync.backend.common.dto.PaginationResponse;
import com.caresync.backend.department.repository.DepartmentRepository;
import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.staff.dto.StaffDtos;
import com.caresync.backend.staff.entity.Department;
import com.caresync.backend.staff.entity.StaffMember;
import com.caresync.backend.staff.repository.StaffDepartmentRepository;
import com.caresync.backend.staff.repository.StaffRepository;
import jakarta.persistence.criteria.JoinType;
import jakarta.persistence.criteria.Predicate;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.PageRequest;
import org.springframework.data.domain.Sort;
import org.springframework.data.jpa.domain.Specification;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Objects;
import java.util.UUID;

@Service
@Transactional
public class StaffService {
    private final AccessContext access;
    private final StaffDepartmentRepository departments;
    private final StaffRepository staff;

    public StaffService(AccessContext access, StaffDepartmentRepository departments, StaffRepository staff) {
        this.access = access;
        this.departments = departments;
        this.staff = staff;
    }

    @Transactional(readOnly = true)
    public List<StaffDtos.DepartmentResponse> departments() {
        requireStaffAdministrator();
        return departments.findAllByHospitalIdAndDeletedFalseOrderByNameAsc(access.hospitalId())
                .stream().map(StaffService::departmentResponse).toList();
    }

    public StaffDtos.DepartmentResponse createDepartment(StaffDtos.DepartmentRequest request) {
        requireStaffAdministrator();
        Department department = new Department(access.hospitalId(), request.name().trim(), request.description());
        if (Boolean.FALSE.equals(request.active())) department.update(request.name().trim(), request.description(), false);
        return departmentResponse(departments.save(department));
    }

    public StaffDtos.DepartmentResponse updateDepartment(long id, StaffDtos.DepartmentRequest request) {
        requireStaffAdministrator();
        Department department = findDepartment(id);
        department.update(request.name().trim(), request.description(), !Boolean.FALSE.equals(request.active()));
        return departmentResponse(department);
    }

    public void deleteDepartment(long id) {
        requireStaffAdministrator();
        Department department = findDepartment(id);
        department.markDeleted();
    }

    @Transactional(readOnly = true)
    public List<StaffDtos.StaffResponse> list(String role) {
        return list(role, null, null, null);
    }

    /** Backwards-compatible list response, capped so older clients never trigger an unbounded query. */
    @Transactional(readOnly = true)
    public List<StaffDtos.StaffResponse> list(String role, String query, Long departmentId, Boolean active) {
        requireStaffAdministrator();
        validateDepartmentFilter(departmentId);
        Page<StaffMember> result = search(role, query, departmentId, active,
                PageRequest.of(0, PaginationRequest.MAX_PAGE_SIZE, staffSort("name", "ASC")));
        return result.getContent().stream().map(StaffService::staffResponse).toList();
    }

    @Transactional(readOnly = true)
    public PaginationResponse<StaffDtos.StaffResponse> page(String role, String query, Long departmentId,
                                                             Boolean active, int page, int size,
                                                             String sortBy, String sortDirection) {
        requireStaffAdministrator();
        if (page < 0 || size < 1 || size > PaginationRequest.MAX_PAGE_SIZE) {
            throw BusinessException.invalid("Invalid page or size");
        }
        validateDepartmentFilter(departmentId);
        PaginationRequest request = new PaginationRequest(page, size);
        Page<StaffMember> result = search(role, query, departmentId, active,
                PageRequest.of(page, size, staffSort(sortBy, sortDirection)));
        List<StaffDtos.StaffResponse> items = result.getContent().stream().map(StaffService::staffResponse).toList();
        return PaginationResponse.of(items, request, result.getTotalElements());
    }

    @Transactional(readOnly = true)
    public StaffDtos.StaffResponse get(long id) {
        requireStaffAdministrator();
        return staffResponse(findStaff(id));
    }

    public StaffDtos.StaffResponse create(StaffDtos.StaffRequest request) {
        requireStaffAdministrator();
        long hospitalId = access.hospitalId();
        Department department = departmentFor(request.departmentId());
        String uuid = request.uuid() == null ? null : UUID.fromString(request.uuid()).toString();
        if (uuid != null) {
            StaffMember prior = staff.findByUuid(uuid).orElse(null);
            if (prior != null) {
                if (Objects.equals(prior.getHospitalId(), hospitalId) && !prior.isDeleted()
                        && matchesRequest(prior, request, department)) {
                    return staffResponse(prior);
                }
                throw BusinessException.conflict("Staff UUID is already associated with a different record");
            }
        }
        StaffMember member = new StaffMember(hospitalId, uuid, request.name().trim(), request.gender(),
                request.dob(), request.phone().trim(), request.email(), request.address(), request.role(),
                department, request.qualification(), request.regNo(), request.photoPath(),
                request.specialisation(), request.consultationFeePaise(), request.followupFeePaise(),
                request.followupDays() == null ? 7 : request.followupDays(),
                request.maxSlotsPerDay() == null ? 30 : request.maxSlotsPerDay(),
                !Boolean.FALSE.equals(request.active()));
        return staffResponse(staff.save(member));
    }

    public StaffDtos.StaffResponse update(long id, StaffDtos.StaffRequest request) {
        requireStaffAdministrator();
        StaffMember member = findStaff(id);
        if (request.uuid() != null && !request.uuid().equalsIgnoreCase(member.getUuid())) {
            throw BusinessException.invalid("Staff UUID cannot be changed during update");
        }
        member.update(request.name().trim(), request.gender(), request.dob(), request.phone().trim(),
                request.email(), request.address(), request.role(), departmentFor(request.departmentId()),
                request.qualification(), request.regNo(), request.photoPath(), request.specialisation(),
                request.consultationFeePaise(), request.followupFeePaise(),
                request.followupDays() == null ? 7 : request.followupDays(),
                request.maxSlotsPerDay() == null ? 30 : request.maxSlotsPerDay(),
                !Boolean.FALSE.equals(request.active()));
        return staffResponse(member);
    }

    public void delete(long id) {
        requireStaffAdministrator();
        findStaff(id).markDeleted();
    }

    private Page<StaffMember> search(String role, String query, Long departmentId, Boolean active,
                                     org.springframework.data.domain.Pageable pageable) {
        String normalizedRole = role == null || role.isBlank() ? null : role.trim().toLowerCase(Locale.ROOT);
        String normalizedQuery = query == null || query.isBlank() ? null : query.trim().toLowerCase(Locale.ROOT);
        return staff.findAll(
                hospitalStaffSpecification(access.hospitalId(), normalizedQuery, normalizedRole, departmentId, active),
                pageable);
    }

    /**
     * Dynamically constructs tenant-scoped Staff predicates so unused filters are omitted
     * rather than bound as untyped null SQL parameters against PostgreSQL.
     */
    private static Specification<StaffMember> hospitalStaffSpecification(
            long hospitalId, String normalizedQuery, String normalizedRole, Long departmentId, Boolean active) {
        return (root, criteriaQuery, cb) -> {
            Class<?> resultType = criteriaQuery == null ? null : criteriaQuery.getResultType();
            if (resultType != Long.class && resultType != long.class) {
                root.fetch("department", JoinType.LEFT);
            }
            List<Predicate> predicates = new ArrayList<>();
            predicates.add(cb.equal(root.get("hospitalId"), hospitalId));
            predicates.add(cb.isFalse(root.get("deleted")));

            if (normalizedQuery != null) {
                String pattern = "%" + normalizedQuery + "%";
                predicates.add(cb.or(
                        cb.like(cb.lower(root.get("name")), pattern),
                        cb.like(cb.lower(cb.coalesce(root.get("email"), "")), pattern),
                        cb.like(cb.lower(root.get("phone")), pattern),
                        cb.like(cb.lower(cb.coalesce(root.get("registrationNumber"), "")), pattern)));
            }
            if (normalizedRole != null) {
                predicates.add(cb.equal(cb.lower(root.get("role")), normalizedRole));
            }
            if (departmentId != null) {
                predicates.add(cb.equal(root.get("department").get("id"), departmentId));
            }
            if (active != null) {
                predicates.add(cb.equal(root.get("active"), active));
            }
            return cb.and(predicates.toArray(Predicate[]::new));
        };
    }

    private void validateDepartmentFilter(Long departmentId) {
        if (departmentId != null) findDepartment(departmentId);
    }

    private static Sort staffSort(String sortBy, String direction) {
        String property = sortBy == null || sortBy.isBlank() ? "name" : sortBy;
        if (!List.of("name", "role", "createdAt", "updatedAt", "active").contains(property)) {
            throw BusinessException.invalid("Unsupported staff sort field");
        }
        Sort.Direction sortDirection;
        try {
            sortDirection = Sort.Direction.fromString(direction == null ? "ASC" : direction);
        } catch (IllegalArgumentException invalidDirection) {
            throw BusinessException.invalid("Unsupported staff sort direction");
        }
        Sort primary = Sort.by(new Sort.Order(sortDirection, property));
        return primary.and(Sort.by(Sort.Order.asc("id")));
    }

    private static boolean matchesRequest(StaffMember member, StaffDtos.StaffRequest request,
                                          Department department) {
        return Objects.equals(member.getName(), request.name().trim())
                && Objects.equals(member.getGender(), request.gender())
                && Objects.equals(member.getDob(), request.dob())
                && Objects.equals(member.getPhone(), request.phone().trim())
                && Objects.equals(member.getEmail(), request.email())
                && Objects.equals(member.getAddress(), request.address() == null ? "" : request.address())
                && Objects.equals(member.getRole(), request.role())
                && Objects.equals(member.getDepartment() == null ? null : member.getDepartment().getId(),
                        department == null ? null : department.getId())
                && Objects.equals(member.getQualification(), request.qualification() == null ? "" : request.qualification())
                && Objects.equals(member.getRegistrationNumber(), request.regNo())
                && Objects.equals(member.getPhotoPath(), request.photoPath())
                && Objects.equals(member.getSpecialisation(), request.specialisation() == null ? "" : request.specialisation())
                && member.getConsultationFeePaise() == request.consultationFeePaise()
                && member.getFollowupFeePaise() == request.followupFeePaise()
                && member.getFollowupDays() == (request.followupDays() == null ? 7 : request.followupDays())
                && member.getMaxSlotsPerDay() == (request.maxSlotsPerDay() == null ? 30 : request.maxSlotsPerDay())
                && member.isActive() == !Boolean.FALSE.equals(request.active());
    }

    private void requireStaffAdministrator() {
        access.requireAnyRole(MembershipRole.HOSPITAL_SUPER_ADMIN,
                MembershipRole.HOSPITAL_ADMIN, MembershipRole.ADMIN);
    }

    private Department departmentFor(Long id) {
        if (id == null) return null;
        return departments.findByIdAndHospitalIdAndDeletedFalse(id, access.hospitalId())
                .orElseThrow(() -> BusinessException.notFound("Department"));
    }

    private Department findDepartment(long id) {
        return departments.findByIdAndHospitalIdAndDeletedFalse(id, access.hospitalId())
                .orElseThrow(() -> BusinessException.notFound("Department"));
    }

    private StaffMember findStaff(long id) {
        return staff.findByIdAndHospitalIdAndDeletedFalse(id, access.hospitalId())
                .orElseThrow(() -> BusinessException.notFound("Staff member"));
    }

    private static StaffDtos.DepartmentResponse departmentResponse(Department department) {
        return new StaffDtos.DepartmentResponse(department.getId(), department.getUuid(), department.getName(),
                department.getDescription(), department.isActive(), department.getCreatedAt(), department.getUpdatedAt());
    }

    private static StaffDtos.StaffResponse staffResponse(StaffMember member) {
        Department department = member.getDepartment();
        return new StaffDtos.StaffResponse(member.getId(), member.getUuid(), member.getName(), member.getGender(),
                member.getDob(), member.getPhone(), member.getEmail(), member.getAddress(), member.getRole(),
                department == null ? null : department.getId(), department == null ? "" : department.getName(),
                member.getQualification(), member.getRegistrationNumber(), member.getPhotoPath(),
                member.getSpecialisation(), member.getConsultationFeePaise(), member.getFollowupFeePaise(),
                member.getFollowupDays(), member.getMaxSlotsPerDay(), member.isActive(), member.getCreatedAt(),
                member.getUpdatedAt());
    }
}
