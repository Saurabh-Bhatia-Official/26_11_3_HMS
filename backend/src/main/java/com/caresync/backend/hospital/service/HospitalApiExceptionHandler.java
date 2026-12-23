package com.caresync.backend.hospital.service;

import org.springframework.core.Ordered;
import org.springframework.core.annotation.Order;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;

import java.util.LinkedHashMap;
import java.util.Map;

@RestControllerAdvice
@Order(Ordered.HIGHEST_PRECEDENCE)
public class HospitalApiExceptionHandler {
    @ExceptionHandler(HospitalApiException.class)
    public ResponseEntity<Map<String, String>> handle(HospitalApiException exception) {
        Map<String, String> body = new LinkedHashMap<>();
        body.put("error", exception.getMessage());
        if (exception.getErrorCode() != null && !exception.getErrorCode().isBlank()) {
            body.put("errorCode", exception.getErrorCode());
        }
        return ResponseEntity.status(exception.getStatus()).body(body);
    }
}
