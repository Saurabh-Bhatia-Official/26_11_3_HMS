package com.caresync.backend.hospital.service;

import org.springframework.http.HttpStatus;

public final class HospitalApiException extends RuntimeException {
    private final HttpStatus status;
    private final String errorCode;

    public HospitalApiException(HttpStatus status, String safeMessage) {
        this(status, safeMessage, null);
    }

    public HospitalApiException(HttpStatus status, String safeMessage, String errorCode) {
        super(safeMessage);
        this.status = status;
        this.errorCode = errorCode;
    }

    public HttpStatus getStatus() { return status; }
    public String getErrorCode() { return errorCode; }
}
