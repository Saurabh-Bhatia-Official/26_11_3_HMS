package com.caresync.backend.tenant;

import com.caresync.backend.membership.entity.MembershipRole;

import java.util.UUID;

/** Immutable hospital scope resolved from the authenticated account and an active database membership. */
public record TenantContext(long accountId, UUID membershipId, UUID hospitalUuid,
                            long hospitalId, MembershipRole membershipRole) {

    /** Fails closed if any part of the active membership-to-tenant identity is absent. */
    public boolean isComplete() {
        return accountId > 0 && membershipId != null && hospitalUuid != null
                && hospitalId > 0 && membershipRole != null;
    }

    /** Checks that a request principal exactly matches this server-resolved membership. */
    public boolean matches(long principalAccountId, Long principalHospitalId, String principalRole) {
        return isComplete() && principalHospitalId != null && principalRole != null
                && accountId == principalAccountId && hospitalId == principalHospitalId
                && membershipRole.name().equals(principalRole);
    }

    public boolean belongsToHospital(long requestedHospitalId) {
        return isComplete() && hospitalId == requestedHospitalId;
    }
}
