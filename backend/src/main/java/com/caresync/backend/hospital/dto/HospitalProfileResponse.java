package com.caresync.backend.hospital.dto;

public record HospitalProfileResponse(String hospitalId, String name, String code, String type,
                                      String address, String phone, String email, String timeZone,
                                      java.util.UUID hospitalUuid) {
    public HospitalProfileResponse(String hospitalId, String name, String code, String type,
                                   String address, String phone, String email, String timeZone) {
        this(hospitalId, name, code, type, address, phone, email, timeZone, null);
    }
}
