package com.caresync.backend.lab.service;

import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.UUID;
import jakarta.persistence.criteria.Predicate;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.PageRequest;
import org.springframework.data.domain.Sort;
import org.springframework.data.jpa.domain.Specification;
import com.caresync.backend.common.dto.PaginationRequest;
import com.caresync.backend.common.dto.PaginationResponse;

import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import com.caresync.backend.common.AccessContext;
import com.caresync.backend.common.BusinessException;
import com.caresync.backend.lab.dto.LabDtos;
import com.caresync.backend.lab.entity.LabOrder;
import com.caresync.backend.lab.entity.LabResult;
import com.caresync.backend.lab.entity.LabTest;
import com.caresync.backend.lab.entity.LabTestParameter;
import com.caresync.backend.lab.repository.LabOrderRepository;
import com.caresync.backend.lab.repository.LabTestRepository;
import com.caresync.backend.patient.entity.Patient;
import com.caresync.backend.patient.repository.PatientRepository;
import com.caresync.backend.reference.ReferenceService;
import com.caresync.backend.staff.entity.StaffMember;
import com.caresync.backend.staff.repository.StaffRepository;

@Service
@Transactional
public class LabService {
    private final AccessContext access;
    private final LabTestRepository tests;
    private final LabOrderRepository orders;
    private final PatientRepository patients;
    private final StaffRepository staff;
    private final ReferenceService references;

    public LabService(AccessContext access, LabTestRepository tests, LabOrderRepository orders,
                      PatientRepository patients, StaffRepository staff, ReferenceService references) {
        this.access = access;
        this.tests = tests;
        this.orders = orders;
        this.patients = patients;
        this.staff = staff;
        this.references = references;
    }

    @Transactional(readOnly = true)
    public List<LabDtos.TestResponse> tests() {
        return tests.findAllByHospitalIdAndDeletedFalseOrderByNameAsc(access.hospitalId())
                .stream().map(LabService::testResponse).toList();
    }

    @Transactional(readOnly = true)
    public LabDtos.TestResponse test(long id) {
        return testResponse(findTest(id));
    }

    public LabDtos.TestResponse createTest(LabDtos.TestRequest request) {
        LabTest test = new LabTest(access.hospitalId(), request.name().trim(), request.category(),
                request.sampleType(), request.pricePaise(), request.turnaroundHours(),
                Boolean.TRUE.equals(request.outsourced()));
        test.replaceParameters(parameters(request.parameters()));
        return testResponse(tests.save(test));
    }

    public LabDtos.TestResponse updateTest(long id, LabDtos.TestRequest request) {
        LabTest test = findTest(id);
        test.update(request.name().trim(), request.category(), request.sampleType(), request.pricePaise(),
                request.turnaroundHours(), Boolean.TRUE.equals(request.outsourced()));
        test.replaceParameters(parameters(request.parameters()));
        return testResponse(test);
    }

    public void deleteTest(long id) { findTest(id).markDeleted(); }

    @Transactional(readOnly = true)
    public List<LabDtos.OrderResponse> orders(String status) {
        List<LabOrder> result = status == null || status.isBlank()
                ? orders.findAllByHospitalIdAndDeletedFalseOrderByOrderedAtDesc(access.hospitalId())
                : orders.findAllByHospitalIdAndDeletedFalseAndStatusIgnoreCaseOrderByOrderedAtDesc(
                        access.hospitalId(), status.trim());
        return result.stream().map(LabService::orderResponse).toList();
    }

    @Transactional(readOnly = true)
    public LabDtos.OrderResponse order(long id) {
        LabOrder order = orders.findByIdAndHospitalIdAndDeletedFalse(id, access.hospitalId())
                .orElseThrow(() -> BusinessException.notFound("Lab order"));
        return orderResponse(order);
    }

    @Transactional(readOnly = true)
    public PaginationResponse<LabDtos.OrderResponse> pageOrders(String status, PaginationRequest page) {
        String normalizedStatus = status == null || status.isBlank() ? null : status.trim().toLowerCase(Locale.ROOT);
        long hospitalId = access.hospitalId();
        Specification<LabOrder> spec = (root, criteriaQuery, cb) -> {
            List<Predicate> predicates = new ArrayList<>();
            predicates.add(cb.equal(root.get("hospitalId"), hospitalId));
            predicates.add(cb.isFalse(root.get("deleted")));
            if (normalizedStatus != null) {
                predicates.add(cb.equal(cb.lower(root.get("status")), normalizedStatus));
            }
            return cb.and(predicates.toArray(Predicate[]::new));
        };
        Page<LabOrder> result = orders.findAll(spec,
                PageRequest.of(page.page(), page.size(), Sort.by(Sort.Order.desc("orderedAt"),
                        Sort.Order.desc("id"))));
        return PaginationResponse.of(result.getContent().stream().map(LabService::orderResponse).toList(),
                page, result.getTotalElements());
    }

    public LabDtos.OrderResponse createOrder(LabDtos.OrderRequest request) {
        long hospitalId = access.hospitalId();
        Patient patient = patients.findByIdAndHospital_HospitalIdAndArchivedAtIsNull(request.patientId(), hospitalId)
                .orElseThrow(() -> BusinessException.notFound("Patient"));
        StaffMember doctor = request.doctorId() == null ? null : staff
                .findByIdAndHospitalIdAndDeletedFalse(request.doctorId(), hospitalId)
                .filter(member -> member.isActive() && member.getRole().equalsIgnoreCase("doctor"))
                .orElseThrow(() -> BusinessException.notFound("Doctor"));
        Long visitId = references.resolveVisitId(request.visitId(), request.visitUuid(), patient.getId());
        LabTest test = findTest(request.testId());
        String uuid = request.uuid() == null ? null : UUID.fromString(request.uuid()).toString();
        if (uuid != null) {
            LabOrder prior = orders.findByUuid(uuid).orElse(null);
            if (prior != null) {
                if (prior.getHospitalId().equals(hospitalId) && !prior.isDeleted()
                        && prior.getPatientId() == patient.getId()
                        && prior.getTest().getId().equals(test.getId())) {
                    return orderResponse(prior);
                }
                throw BusinessException.conflict("Lab order UUID is already associated with a different record");
            }
        }
        String number = "LAB-" + UUID.randomUUID().toString().substring(0, 12).toUpperCase();
        LabOrder order = new LabOrder(hospitalId, uuid, number, patient.getId(), patient.getName(),
                patient.getUhid(), visitId, doctor == null ? null : doctor.getId(),
                doctor == null ? null : doctor.getName(), test,
                request.priority() == null ? "routine" : request.priority(), request.notes());
        return orderResponse(orders.save(order));
    }

    public LabDtos.OrderResponse collect(long id) {
        LabOrder order = findOrderForUpdate(id);
        order.collect();
        return orderResponse(order);
    }

    public LabDtos.OrderResponse startProcessing(long id) {
        LabOrder order = findOrderForUpdate(id);
        order.startProcessing();
        return orderResponse(order);
    }

    public LabDtos.OrderResponse enterResults(long id, LabDtos.ResultRequest request) {
        LabOrder order = findOrderForUpdate(id);
        Set<String> names = new HashSet<>();
        for (LabDtos.ResultValueRequest result : request.results()) {
            if (!names.add(result.parameterName().trim().toLowerCase())) {
                throw BusinessException.invalid("Result parameter names must be unique");
            }
        }
        Set<String> required = order.getTest().getParameters().stream()
                .map(parameter -> parameter.getParameterName().trim().toLowerCase()).collect(java.util.stream.Collectors.toSet());
        if (!required.isEmpty() && !required.equals(names)) {
            throw BusinessException.invalid("Results must include each configured test parameter exactly once");
        }
        if (!order.getResults().isEmpty()) {
            if (sameResults(order.getResults(), request.results())) return orderResponse(order);
            throw BusinessException.conflict("Results already exist; corrections require an approved amendment workflow");
        }
        List<LabResult> results = request.results().stream()
                .map(result -> new LabResult(result.parameterName().trim(), result.value().trim(), result.unit(),
                        result.referenceRange(), result.abnormalFlag())).toList();
        order.enterResults(results, access.userId());
        orders.flush();
        return orderResponse(order);
    }

    public LabDtos.OrderResponse verify(long id) {
        LabOrder order = findOrderForUpdate(id);
        order.verify(access.userId());
        return orderResponse(order);
    }

    public LabDtos.OrderResponse deliver(long id) {
        LabOrder order = findOrderForUpdate(id);
        order.deliver();
        return orderResponse(order);
    }

    private List<LabTestParameter> parameters(List<LabDtos.ParameterRequest> requests) {
        if (requests == null) return List.of();
        Set<String> names = new HashSet<>();
        return requests.stream().map(parameter -> {
            String name = parameter.parameterName().trim();
            if (!names.add(name.toLowerCase())) throw BusinessException.invalid("Test parameter names must be unique");
            if (parameter.rangeLow() != null && !Double.isFinite(parameter.rangeLow())
                    || parameter.rangeHigh() != null && !Double.isFinite(parameter.rangeHigh())) {
                throw BusinessException.invalid("Parameter ranges must be finite numbers");
            }
            if (parameter.rangeLow() != null && parameter.rangeHigh() != null
                    && parameter.rangeLow() > parameter.rangeHigh()) {
                throw BusinessException.invalid("Parameter lower range cannot exceed its upper range");
            }
            return new LabTestParameter(name, parameter.unit(), parameter.rangeLow(), parameter.rangeHigh(),
                    parameter.referenceText());
        }).toList();
    }

    private static boolean sameResults(List<LabResult> persisted, List<LabDtos.ResultValueRequest> requested) {
        if (persisted.size() != requested.size()) return false;
        java.util.Map<String, LabDtos.ResultValueRequest> byName = new java.util.HashMap<>();
        for (LabDtos.ResultValueRequest result : requested) {
            byName.put(result.parameterName().trim().toLowerCase(), result);
        }
        for (LabResult result : persisted) {
            LabDtos.ResultValueRequest candidate = byName.get(result.getParameterName().trim().toLowerCase());
            if (candidate == null
                    || !result.getResultValue().equals(candidate.value().trim())
                    || !result.getUnit().equals(candidate.unit() == null ? "" : candidate.unit())
                    || !result.getReferenceRange().equals(candidate.referenceRange() == null ? "" : candidate.referenceRange())
                    || !result.getAbnormalFlag().equals(candidate.abnormalFlag() == null ? "normal" : candidate.abnormalFlag())) {
                return false;
            }
        }
        return true;
    }

    private LabTest findTest(long id) {
        return tests.findByIdAndHospitalIdAndDeletedFalse(id, access.hospitalId())
                .orElseThrow(() -> BusinessException.notFound("Lab test"));
    }

    private LabOrder findOrderForUpdate(long id) {
        return orders.findForUpdate(id, access.hospitalId())
                .orElseThrow(() -> BusinessException.notFound("Lab order"));
    }

    private static LabDtos.TestResponse testResponse(LabTest test) {
        List<LabDtos.ParameterResponse> parameters = test.getParameters().stream()
                .map(parameter -> new LabDtos.ParameterResponse(parameter.getId(), parameter.getParameterName(),
                        parameter.getUnit(), parameter.getRangeLow(), parameter.getRangeHigh(),
                        parameter.getReferenceText())).toList();
        return new LabDtos.TestResponse(test.getId(), test.getUuid(), test.getName(), test.getCategory(),
                test.getSampleType(), test.getPricePaise(), test.getTurnaroundHours(), test.isOutsourced(),
                test.getCreatedAt(), test.getUpdatedAt(), parameters);
    }

    private static LabDtos.OrderResponse orderResponse(LabOrder order) {
        List<LabDtos.ResultResponse> results = order.getResults().stream()
                .map(result -> new LabDtos.ResultResponse(result.getId(), result.getParameterName(),
                        result.getResultValue(), result.getUnit(), result.getReferenceRange(),
                        result.getAbnormalFlag())).toList();
        return new LabDtos.OrderResponse(order.getId(), order.getUuid(), order.getOrderNo(), order.getPatientId(),
                order.getPatientName(), order.getUhid(), order.getVisitId(), order.getDoctorId(),
                order.getDoctorName(), order.getTest().getId(), order.getTest().getName(),
                order.getTest().getSampleType(), order.getPriority(), order.getStatus(), order.getNotes(),
                order.getOrderedAt(), order.getSampleCollectedAt(), order.getResultedAt(), order.getVerifiedAt(),
                order.getEnteredBy(), order.getVerifiedBy(), results);
    }
}
