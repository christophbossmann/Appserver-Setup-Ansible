package dev.starter;

import java.util.Map;

import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
class DbController {
    private final JdbcTemplate jdbc;

    DbController(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    @GetMapping("/api/db")
    Map<String, Object> db() {
        // table greeting: created by the Liquibase changeset db/changelog/001-greeting.sql
        Map<String, Object> row = jdbc.queryForMap(
            "SELECT version() AS version, now() AS time,"
                + " (SELECT message FROM greeting ORDER BY id LIMIT 1) AS greeting");
        return Map.of(
            "database", "postgres",
            "greeting", String.valueOf(row.get("greeting")),
            "version", String.valueOf(row.get("version")),
            "time", String.valueOf(row.get("time")));
    }
}
