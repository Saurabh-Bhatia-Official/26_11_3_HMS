package com.caresync.backend.sync;

import java.nio.ByteBuffer;
import java.sql.Connection;
import java.sql.DatabaseMetaData;
import java.sql.DriverManager;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.ResultSetMetaData;
import java.sql.SQLException;
import java.sql.Timestamp;
import java.sql.Types;
import java.time.Instant;
import java.time.LocalDate;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicBoolean;

import javax.sql.DataSource;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.context.event.ApplicationReadyEvent;
import org.springframework.context.event.EventListener;
import org.springframework.core.env.Environment;
import org.springframework.core.env.Profiles;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;

/**
 * Automatic two-way synchronization between the local offline SQLite database
 * and the online PostgreSQL database whenever both endpoints are configured
 * and reachable. Runs automatically on startup and on a background schedule
 * without requiring any manual sync trigger.
 */
@Service
public class DatabaseSyncService {
    private static final Logger log = LoggerFactory.getLogger(DatabaseSyncService.class);

    record TableSyncSpec(String tableName, String keyColumn, String updatedAtColumn) {}

    private static final List<TableSyncSpec> SYNC_TABLES = List.of(
            new TableSyncSpec("hospitals", "hospital_uuid", "created_at"),
            new TableSyncSpec("auth_accounts", "username", null),
            new TableSyncSpec("hospital_memberships", "membership_id", "updated_at"),
            new TableSyncSpec("staff_departments", "uuid", "updated_at"),
            new TableSyncSpec("staff", "uuid", "updated_at"),
            new TableSyncSpec("patients", "patient_uuid", "updated_at"),
            new TableSyncSpec("doctor_profiles", "doctor_uuid", "updated_at"),
            new TableSyncSpec("appointments", "appointment_uuid", "updated_at"),
            new TableSyncSpec("opd_visits", "uuid", "updated_at"),
            new TableSyncSpec("ipd_admissions", "uuid", "updated_at"),
            new TableSyncSpec("wards", "uuid", "updated_at"),
            new TableSyncSpec("rooms", "uuid", "updated_at"),
            new TableSyncSpec("beds", "uuid", "updated_at"),
            new TableSyncSpec("pharmacy_suppliers", "uuid", "updated_at"),
            new TableSyncSpec("medicines", "uuid", "updated_at"),
            new TableSyncSpec("medicine_batches", "uuid", "updated_at"),
            new TableSyncSpec("lab_tests", "uuid", "updated_at"),
            new TableSyncSpec("lab_orders", "uuid", "updated_at"),
            new TableSyncSpec("billable_services", "uuid", "updated_at"),
            new TableSyncSpec("invoices", "uuid", "updated_at")
    );

    private final DataSource primaryDataSource;
    private final Environment environment;
    private final boolean syncEnabled;
    private final String primaryUrl;
    private final String peerPostgresUrl;
    private final String peerPostgresUser;
    private final String peerPostgresPassword;
    private final String peerSqliteUrl;

    private final AtomicBoolean running = new AtomicBoolean(false);
    private volatile SyncStatusSnapshot status;

    public record SyncStatusSnapshot(
            String primaryDatabase,
            String peerDatabase,
            boolean autoSyncEnabled,
            boolean peerConfigured,
            boolean peerConnected,
            boolean syncing,
            Instant lastSyncedAt,
            int lastSyncedRows,
            String lastError
    ) {}

    public DatabaseSyncService(
            DataSource primaryDataSource,
            Environment environment,
            @Value("${caresync.sync.enabled:true}") boolean syncEnabled,
            @Value("${spring.datasource.url:}") String primaryUrl,
            @Value("${caresync.sync.postgres.url:}") String peerPostgresUrl,
            @Value("${caresync.sync.postgres.username:}") String peerPostgresUser,
            @Value("${caresync.sync.postgres.password:}") String peerPostgresPassword,
            @Value("${caresync.sync.sqlite.url:jdbc:sqlite:./data/caresyncdb.sqlite}") String peerSqliteUrl
    ) {
        this.primaryDataSource = primaryDataSource;
        this.environment = environment;
        this.syncEnabled = syncEnabled
                && !isProductionProfile(environment);
        this.primaryUrl = primaryUrl == null ? "" : primaryUrl.trim();
        this.peerPostgresUrl = resolvePostgresPeerUrl(peerPostgresUrl);
        this.peerPostgresUser = resolvePostgresPeerUser(peerPostgresUser);
        this.peerPostgresPassword = resolvePostgresPeerPassword(peerPostgresPassword);
        this.peerSqliteUrl = peerSqliteUrl == null ? "" : peerSqliteUrl.trim();

        boolean primaryIsPg = isPostgresUrl(this.primaryUrl);
        boolean primaryIsSqlite = isSqliteUrl(this.primaryUrl);
        boolean peerConfigured = this.syncEnabled
                && ((primaryIsSqlite && !this.peerPostgresUrl.isBlank())
                || (primaryIsPg && !this.peerSqliteUrl.isBlank()));
        this.status = new SyncStatusSnapshot(
                primaryIsPg ? "postgresql" : (primaryIsSqlite ? "sqlite" : "other"),
                primaryIsPg ? "sqlite" : (primaryIsSqlite && !this.peerPostgresUrl.isBlank() ? "postgresql" : "none"),
                this.syncEnabled,
                peerConfigured,
                false,
                false,
                null,
                0,
                null
        );
    }

    public SyncStatusSnapshot getStatus() {
        return status;
    }

    @EventListener(ApplicationReadyEvent.class)
    public void onStartup() {
        if (shouldSkipAutoSync()) return;
        synchronizeTwoWay();
    }

    @Scheduled(fixedDelayString = "${caresync.sync.interval-ms:15000}", initialDelay = 15000)
    public void scheduledSync() {
        if (shouldSkipAutoSync()) return;
        synchronizeTwoWay();
    }

    public SyncStatusSnapshot synchronizeTwoWay() {
        if (!syncEnabled || !status.peerConfigured()) {
            return status;
        }
        if (!running.compareAndSet(false, true)) {
            return status;
        }
        status = new SyncStatusSnapshot(
                status.primaryDatabase(),
                status.peerDatabase(),
                status.autoSyncEnabled(),
                status.peerConfigured(),
                status.peerConnected(),
                true,
                status.lastSyncedAt(),
                status.lastSyncedRows(),
                status.lastError()
        );
        int totalSynced = 0;
        try (Connection primary = primaryDataSource.getConnection();
             Connection peer = openPeerConnection()) {
            boolean primaryIsPg = isPostgresUrl(primaryUrl);
            Connection pgConn = primaryIsPg ? primary : peer;
            Connection sqliteConn = primaryIsPg ? peer : primary;

            for (TableSyncSpec spec : SYNC_TABLES) {
                totalSynced += syncTableBidirectional(sqliteConn, pgConn, spec);
            }

            status = new SyncStatusSnapshot(
                    status.primaryDatabase(),
                    status.peerDatabase(),
                    true,
                    true,
                    true,
                    false,
                    Instant.now(),
                    totalSynced,
                    null
            );
        } catch (Exception ex) {
            log.debug("Two-way DB sync skipped/deferred: {}", ex.getMessage());
            status = new SyncStatusSnapshot(
                    status.primaryDatabase(),
                    status.peerDatabase(),
                    true,
                    true,
                    false,
                    false,
                    status.lastSyncedAt(),
                    status.lastSyncedRows(),
                    ex.getMessage()
            );
        } finally {
            running.set(false);
        }
        return status;
    }

    private boolean shouldSkipAutoSync() {
        return !syncEnabled
                || environment.acceptsProfiles(Profiles.of("test"))
                || isH2Url(primaryUrl)
                || !status.peerConfigured();
    }

    private static boolean isProductionProfile(Environment environment) {
        for (String profile : environment.getActiveProfiles()) {
            if ("neon".equalsIgnoreCase(profile)
                    || "prod".equalsIgnoreCase(profile)
                    || "production".equalsIgnoreCase(profile)) {
                return true;
            }
        }
        return false;
    }

    private Connection openPeerConnection() throws SQLException {
        if (isPostgresUrl(primaryUrl)) {
            return DriverManager.getConnection(peerSqliteUrl);
        }
        return DriverManager.getConnection(peerPostgresUrl, peerPostgresUser, peerPostgresPassword);
    }

    int syncTableBidirectional(Connection sqliteConn, Connection pgConn, TableSyncSpec spec) throws SQLException {
        Map<String, ColumnInfo> sqliteCols = readColumns(sqliteConn, spec.tableName());
        Map<String, ColumnInfo> pgCols = readColumns(pgConn, spec.tableName());
        if (sqliteCols.isEmpty() || pgCols.isEmpty()) {
            return 0;
        }
        if (!sqliteCols.containsKey(spec.keyColumn()) || !pgCols.containsKey(spec.keyColumn())) {
            return 0;
        }

        List<String> sharedCols = new ArrayList<>();
        for (String col : pgCols.keySet()) {
            ColumnInfo pgInfo = pgCols.get(col);
            if (sqliteCols.containsKey(col) && !pgInfo.generated()) {
                sharedCols.add(col);
            }
        }
        if (sharedCols.isEmpty()) {
            return 0;
        }

        Map<String, Map<String, Object>> sqliteRows = loadRows(sqliteConn, spec.tableName(), spec.keyColumn(), sharedCols);
        Map<String, Map<String, Object>> pgRows = loadRows(pgConn, spec.tableName(), spec.keyColumn(), sharedCols);

        int synced = 0;
        // 1. Push missing or newer SQLite rows -> PostgreSQL
        for (Map.Entry<String, Map<String, Object>> entry : sqliteRows.entrySet()) {
            String key = entry.getKey();
            Map<String, Object> localRow = entry.getValue();
            Map<String, Object> remoteRow = pgRows.get(key);
            if (remoteRow == null) {
                if (insertRow(pgConn, spec.tableName(), sharedCols, pgCols, localRow, true)) {
                    synced++;
                }
            } else if (isNewer(localRow, remoteRow, spec.updatedAtColumn())) {
                if (updateRow(pgConn, spec.tableName(), spec.keyColumn(), sharedCols, pgCols, localRow)) {
                    synced++;
                }
            }
        }

        // 2. Pull missing or newer PostgreSQL rows -> SQLite
        for (Map.Entry<String, Map<String, Object>> entry : pgRows.entrySet()) {
            String key = entry.getKey();
            Map<String, Object> remoteRow = entry.getValue();
            Map<String, Object> localRow = sqliteRows.get(key);
            if (localRow == null) {
                if (insertRow(sqliteConn, spec.tableName(), sharedCols, sqliteCols, remoteRow, false)) {
                    synced++;
                }
            } else if (isNewer(remoteRow, localRow, spec.updatedAtColumn())) {
                if (updateRow(sqliteConn, spec.tableName(), spec.keyColumn(), sharedCols, sqliteCols, remoteRow)) {
                    synced++;
                }
            }
        }
        return synced;
    }

    private record ColumnInfo(String name, int sqlType, String typeName, boolean generated) {}

    private Map<String, ColumnInfo> readColumns(Connection conn, String tableName) throws SQLException {
        Map<String, ColumnInfo> cols = new LinkedHashMap<>();
        DatabaseMetaData meta = conn.getMetaData();
        String schema = isPostgresConnection(conn) ? "public" : null;
        String[] tableCandidates = {tableName, tableName.toUpperCase(Locale.ROOT)};
        for (String candidate : tableCandidates) {
            try (ResultSet rs = meta.getColumns(null, schema, candidate, null)) {
                while (rs.next()) {
                    String colName = rs.getString("COLUMN_NAME").toLowerCase(Locale.ROOT);
                    int dataType = rs.getInt("DATA_TYPE");
                    String typeName = rs.getString("TYPE_NAME");
                    String isGenerated = "";
                    try {
                        isGenerated = rs.getString("IS_GENERATEDCOLUMN");
                    } catch (SQLException ignored) {
                    }
                    cols.put(colName, new ColumnInfo(colName, dataType, typeName == null ? "" : typeName,
                            "YES".equalsIgnoreCase(isGenerated)));
                }
            }
            if (!cols.isEmpty()) break;
        }
        return cols;
    }

    private Map<String, Map<String, Object>> loadRows(
            Connection conn, String tableName, String keyCol, List<String> cols) throws SQLException {
        Map<String, Map<String, Object>> rows = new LinkedHashMap<>();
        String colList = String.join(", ", cols);
        String sql = "SELECT " + colList + " FROM " + tableName;
        try (PreparedStatement ps = conn.prepareStatement(sql);
             ResultSet rs = ps.executeQuery()) {
            ResultSetMetaData md = rs.getMetaData();
            while (rs.next()) {
                Map<String, Object> row = new HashMap<>();
                for (int i = 1; i <= md.getColumnCount(); i++) {
                    String colName = md.getColumnName(i).toLowerCase(Locale.ROOT);
                    row.put(colName, rs.getObject(i));
                }
                String normalizedKey = normalizeKey(row.get(keyCol));
                if (normalizedKey != null) {
                    rows.put(normalizedKey, row);
                }
            }
        }
        return rows;
    }

    private boolean insertRow(
            Connection target,
            String tableName,
            List<String> cols,
            Map<String, ColumnInfo> targetCols,
            Map<String, Object> sourceRow,
            boolean targetIsPostgres) {
        List<String> insertCols = new ArrayList<>();
        for (String col : cols) {
            // Skip auto-increment id on insert so each DB sequence stays consistent unless it's the natural key
            if ("id".equals(col) && targetIsPostgres) {
                continue;
            }
            insertCols.add(col);
        }
        String placeholders = String.join(", ", insertCols.stream().map(c -> "?").toList());
        String sql = "INSERT INTO " + tableName + " (" + String.join(", ", insertCols) + ") VALUES (" + placeholders + ")";
        try (PreparedStatement ps = target.prepareStatement(sql)) {
            for (int i = 0; i < insertCols.size(); i++) {
                String col = insertCols.get(i);
                setConvertedParam(ps, i + 1, sourceRow.get(col), targetCols.get(col), targetIsPostgres);
            }
            return ps.executeUpdate() > 0;
        } catch (SQLException ex) {
            log.debug("Sync insert skipped on {}.{}: {}", tableName, sourceRow, ex.getMessage());
            return false;
        }
    }

    private boolean updateRow(
            Connection target,
            String tableName,
            String keyCol,
            List<String> cols,
            Map<String, ColumnInfo> targetCols,
            Map<String, Object> sourceRow) {
        boolean targetIsPostgres = isPostgresConnection(target);
        List<String> updateCols = new ArrayList<>();
        for (String col : cols) {
            if (!col.equals(keyCol) && !"id".equals(col)) {
                updateCols.add(col);
            }
        }
        if (updateCols.isEmpty()) return false;
        String assignments = String.join(", ", updateCols.stream().map(c -> c + " = ?").toList());
        String sql = "UPDATE " + tableName + " SET " + assignments + " WHERE " + keyCol + " = ?";
        try (PreparedStatement ps = target.prepareStatement(sql)) {
            int idx = 1;
            for (String col : updateCols) {
                setConvertedParam(ps, idx++, sourceRow.get(col), targetCols.get(col), targetIsPostgres);
            }
            setConvertedParam(ps, idx, sourceRow.get(keyCol), targetCols.get(keyCol), targetIsPostgres);
            return ps.executeUpdate() > 0;
        } catch (SQLException ex) {
            log.debug("Sync update skipped on {}: {}", tableName, ex.getMessage());
            return false;
        }
    }

    private void setConvertedParam(
            PreparedStatement ps, int index, Object value, ColumnInfo targetCol, boolean targetIsPostgres)
            throws SQLException {
        if (value == null) {
            ps.setObject(index, null);
            return;
        }
        String typeLower = targetCol.typeName().toLowerCase(Locale.ROOT);
        if (typeLower.contains("uuid")) {
            UUID uuid = toUuid(value);
            ps.setObject(index, uuid != null ? uuid : value.toString());
            return;
        }
        if (!targetIsPostgres && targetCol.sqlType() == Types.BLOB && value instanceof UUID uuid) {
            ps.setBytes(index, uuidToBytes(uuid));
            return;
        }
        if (targetIsPostgres && (targetCol.sqlType() == Types.BOOLEAN || targetCol.sqlType() == Types.BIT || typeLower.contains("bool"))) {
            if (value instanceof Number num) {
                ps.setBoolean(index, num.intValue() != 0);
                return;
            }
            if (value instanceof String s) {
                ps.setBoolean(index, "1".equals(s) || Boolean.parseBoolean(s));
                return;
            }
        }
        if (!targetIsPostgres && value instanceof Boolean b) {
            ps.setInt(index, b ? 1 : 0);
            return;
        }
        if (targetIsPostgres && (typeLower.contains("timestamp") || targetCol.sqlType() == Types.TIMESTAMP || targetCol.sqlType() == Types.TIMESTAMP_WITH_TIMEZONE)) {
            Timestamp ts = toTimestamp(value);
            if (ts != null) {
                ps.setTimestamp(index, ts);
                return;
            }
        }
        if (targetIsPostgres && targetCol.sqlType() == Types.DATE) {
            LocalDate d = toLocalDate(value);
            if (d != null) {
                ps.setDate(index, java.sql.Date.valueOf(d));
                return;
            }
        }
        if (!targetIsPostgres && value instanceof UUID uuid) {
            ps.setString(index, uuid.toString());
            return;
        }
        ps.setObject(index, value);
    }

    private static boolean isNewer(Map<String, Object> candidate, Map<String, Object> existing, String updatedAtCol) {
        if (updatedAtCol == null) return false;
        Instant candidateTs = toInstant(candidate.get(updatedAtCol));
        Instant existingTs = toInstant(existing.get(updatedAtCol));
        return candidateTs != null && existingTs != null && candidateTs.isAfter(existingTs);
    }

    private static String normalizeKey(Object value) {
        if (value == null) return null;
        UUID uuid = toUuid(value);
        if (uuid != null) return uuid.toString().toLowerCase(Locale.ROOT);
        return value.toString().trim().toLowerCase(Locale.ROOT);
    }

    private static UUID toUuid(Object value) {
        if (value instanceof UUID u) return u;
        if (value instanceof byte[] bytes && bytes.length == 16) {
            ByteBuffer bb = ByteBuffer.wrap(bytes);
            return new UUID(bb.getLong(), bb.getLong());
        }
        if (value instanceof String s && s.length() == 36) {
            try {
                return UUID.fromString(s);
            } catch (IllegalArgumentException ignored) {
                return null;
            }
        }
        return null;
    }

    private static byte[] uuidToBytes(UUID uuid) {
        ByteBuffer bb = ByteBuffer.allocate(16);
        bb.putLong(uuid.getMostSignificantBits());
        bb.putLong(uuid.getLeastSignificantBits());
        return bb.array();
    }

    private static Instant toInstant(Object value) {
        if (value == null) return null;
        if (value instanceof Timestamp ts) return ts.toInstant();
        if (value instanceof OffsetDateTime odt) return odt.toInstant();
        if (value instanceof Instant i) return i;
        if (value instanceof Number num) return Instant.ofEpochMilli(num.longValue());
        if (value instanceof String s && !s.isBlank()) {
            try {
                return Instant.parse(s.trim());
            } catch (Exception ignored) {
                try {
                    return Timestamp.valueOf(s.trim().replace('T', ' ').replace("Z", "")).toInstant();
                } catch (Exception ignored2) {
                    return null;
                }
            }
        }
        return null;
    }

    private static Timestamp toTimestamp(Object value) {
        Instant instant = toInstant(value);
        return instant != null ? Timestamp.from(instant) : null;
    }

    private static LocalDate toLocalDate(Object value) {
        if (value instanceof java.sql.Date d) return d.toLocalDate();
        if (value instanceof LocalDate d) return d;
        if (value instanceof Timestamp ts) return ts.toInstant().atZone(ZoneOffset.UTC).toLocalDate();
        if (value instanceof Number n) return Instant.ofEpochMilli(n.longValue()).atZone(ZoneOffset.UTC).toLocalDate();
        if (value instanceof String s && s.length() >= 10) {
            try {
                return LocalDate.parse(s.substring(0, 10));
            } catch (Exception ignored) {
                return null;
            }
        }
        return null;
    }

    private String resolvePostgresPeerUrl(String configured) {
        if (configured != null && !configured.isBlank()) return configured.trim();
        String neon = environment.getProperty("NEON_JDBC_URL", "");
        if (!neon.isBlank()) return neon.trim();
        String localPg = environment.getProperty("LOCAL_DB_URL", "");
        if (isPostgresUrl(localPg)) return localPg.trim();
        return "";
    }

    private String resolvePostgresPeerUser(String configured) {
        if (configured != null && !configured.isBlank()) return configured.trim();
        String neon = environment.getProperty("NEON_DB_USERNAME", "");
        if (!neon.isBlank()) return neon.trim();
        return environment.getProperty("LOCAL_DB_USERNAME", "postgres").trim();
    }

    private String resolvePostgresPeerPassword(String configured) {
        if (configured != null && !configured.isBlank()) return configured;
        String neon = environment.getProperty("NEON_DB_PASSWORD", "");
        if (!neon.isBlank()) return neon;
        return environment.getProperty("LOCAL_DB_PASSWORD", "");
    }

    private static boolean isPostgresUrl(String url) {
        return url != null && url.startsWith("jdbc:postgresql:");
    }

    private static boolean isSqliteUrl(String url) {
        return url != null && url.startsWith("jdbc:sqlite:");
    }

    private static boolean isH2Url(String url) {
        return url != null && url.startsWith("jdbc:h2:");
    }

    private static boolean isPostgresConnection(Connection conn) {
        try {
            return conn.getMetaData().getDatabaseProductName().toLowerCase(Locale.ROOT).contains("postgres");
        } catch (SQLException ex) {
            return false;
        }
    }
}
