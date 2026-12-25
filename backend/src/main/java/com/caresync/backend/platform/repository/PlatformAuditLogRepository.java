package com.caresync.backend.platform.repository;

import com.caresync.backend.platform.entity.PlatformAuditLog;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

import java.util.List;
import java.util.UUID;

public interface PlatformAuditLogRepository extends JpaRepository<PlatformAuditLog, UUID> {
    List<PlatformAuditLog> findTop15ByOrderByOccurredAtDesc();

    @Query("select l from PlatformAuditLog l "
            + "where (:action is null or upper(l.action) = :action) "
            + "and (:result is null or upper(l.result) = :result) "
            + "and (:query is null or lower(coalesce(l.actorUsername, '')) like :query "
            + "     or lower(l.action) like :query "
            + "     or lower(l.targetEntity) like :query "
            + "     or lower(coalesce(l.targetId, '')) like :query "
            + "     or lower(coalesce(l.reason, '')) like :query) "
            + "order by l.occurredAt desc")
    Page<PlatformAuditLog> search(@Param("action") String action,
                                  @Param("result") String result,
                                  @Param("query") String query,
                                  Pageable pageable);
}
