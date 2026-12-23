package com.caresync.backend.hospital.dto;

public record HospitalProfileResponse(String hospitalId, String name, String code, String type,
                                      String address, String phone, String email, String timeZone,
                                      java.util.UUID hospitalUuid, String status,
                                      java.util.UUID organizationId) {
    public HospitalProfileResponse(String hospitalId, String name, String code, String type,
                                   String address, String phone, String email, String timeZone) {
        this(hospitalId, name, code, type, address, phone, email, timeZone, null, null, null);
    }

    public HospitalProfileResponse(String hospitalId, String name, String code, String type,
                                   String address, String phone, String email, String timeZone,
                                   java.util.UUID hospitalUuid) {
        this(hospitalId, name, code, type, address, phone, email, timeZone, hospitalUuid, null, null);
    }

    public HospitalProfileResponse(String hospitalId, String name, String code, String type,
                                   String address, String phone, String email, String timeZone,
                                   java.util.UUID hospitalUuid, String status) {
        this(hospitalId, name, code, type, address, phone, email, timeZone, hospitalUuid, status, null);
    }
}
