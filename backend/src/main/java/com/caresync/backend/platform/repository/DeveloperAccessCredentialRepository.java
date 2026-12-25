package com.caresync.backend.platform.repository;

import com.caresync.backend.platform.entity.DeveloperAccessCredential;
import jakarta.persistence.LockModeType;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Lock;
import org.springframework.data.jpa.repository.Query;

import java.util.Optional;

public interface DeveloperAccessCredentialRepository extends JpaRepository<DeveloperAccessCredential, Short> {
    @Lock(LockModeType.PESSIMISTIC_WRITE)
    @Query("select d from DeveloperAccessCredential d where d.id = 1")
    Optional<DeveloperAccessCredential> findSingletonForUpdate();
}
