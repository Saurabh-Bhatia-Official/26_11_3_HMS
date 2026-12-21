package com.caresync.backend.facility.controller;

import com.caresync.backend.hospital.entity.Hospital;
import com.caresync.backend.hospital.entity.HospitalStatus;
import com.caresync.backend.hospital.repository.HospitalRepository;
import com.caresync.backend.membership.entity.HospitalMembership;
import com.caresync.backend.membership.entity.MembershipRole;
import com.caresync.backend.membership.repository.HospitalMembershipRepository;
import com.caresync.backend.security.AuthAccount;
import com.caresync.backend.security.AuthAccountRepository;
import org.springframework.security.crypto.password.PasswordEncoder;

import java.time.Instant;
import java.util.UUID;

final class FacilityControllerTestAccounts {
    static final long HOSPITAL_A = 123456789042L;
    static final long HOSPITAL_B = 123456789099L;

    private FacilityControllerTestAccounts() {}

    static void provision(AuthAccountRepository accounts, HospitalRepository hospitals,
                          HospitalMembershipRepository memberships, PasswordEncoder encoder) {
        provisionOne("admin42", HOSPITAL_A, accounts, hospitals, memberships, encoder);
        provisionOne("admin99", HOSPITAL_B, accounts, hospitals, memberships, encoder);
    }

    private static void provisionOne(String username, long hospitalId, AuthAccountRepository accounts,
                                     HospitalRepository hospitals, HospitalMembershipRepository memberships,
                                     PasswordEncoder encoder) {
        Hospital hospital = hospitals.findByHospitalIdAndStatus(hospitalId, HospitalStatus.APPROVED)
                .orElseGet(() -> {
                    Hospital created = new Hospital(UUID.randomUUID(), "Facility Test " + hospitalId,
                            "FACILITY-" + hospitalId, "Clinic", null, null, null, null, Instant.now());
                    created.approve(hospitalId);
                    return hospitals.saveAndFlush(created);
                });
        AuthAccount account = accounts.saveAndFlush(new AuthAccount(username, encoder.encode("TestPassword123!"),
                "Facility Admin", "ADMIN", hospitalId));
        memberships.saveAndFlush(new HospitalMembership(UUID.randomUUID(), account, hospital,
                MembershipRole.ADMIN, Instant.now()));
    }
}
