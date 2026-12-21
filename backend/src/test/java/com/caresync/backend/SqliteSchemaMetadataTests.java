package com.caresync.backend;

import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.context.ActiveProfiles;

import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.Statement;

import static org.junit.jupiter.api.Assertions.assertEquals;

@SpringBootTest(properties = {
        "caresync.security.jwt-secret=local-sqlite-metadata-test-secret-123456789",
        "caresync.sync.enabled=false",
        "spring.datasource.url=jdbc:sqlite:file:caresync-metadata-test?mode=memory&cache=shared",
        "spring.datasource.driver-class-name=org.sqlite.JDBC",
        "spring.datasource.hikari.maximum-pool-size=1",
        "spring.jpa.database-platform=org.hibernate.community.dialect.SQLiteDialect",
        "spring.jpa.hibernate.ddl-auto=update"
})
@ActiveProfiles("local")
class SqliteSchemaMetadataTests {
    private static final Connection schemaConnection = createLargeSchema();

    @Autowired
    private JdbcTemplate jdbc;

    @Test
    void applicationStartsAndPreservesLargeSqliteSchema() {
        Integer tableCount = jdbc.queryForObject(
                "select count(*) from sqlite_master where type = 'table' and name like 'metadata_probe_%'",
                Integer.class);
        assertEquals(50, tableCount);
    }

    private static Connection createLargeSchema() {
        try {
            Connection connection = DriverManager.getConnection(
                    "jdbc:sqlite:file:caresync-metadata-test?mode=memory&cache=shared");
            try (Statement statement = connection.createStatement()) {
                for (int table = 0; table < 50; table++) {
                    int columnCount = table < 28 ? 12 : 11;
                    StringBuilder createTable = new StringBuilder("CREATE TABLE metadata_probe_")
                            .append(table)
                            .append(" (");
                    for (int column = 0; column < columnCount; column++) {
                        if (column > 0) {
                            createTable.append(", ");
                        }
                        createTable.append("column_").append(column).append(" TEXT");
                    }
                    statement.execute(createTable.append(')').toString());
                }
            }
            return connection;
        } catch (Exception exception) {
            throw new ExceptionInInitializerError(exception);
        }
    }
}
