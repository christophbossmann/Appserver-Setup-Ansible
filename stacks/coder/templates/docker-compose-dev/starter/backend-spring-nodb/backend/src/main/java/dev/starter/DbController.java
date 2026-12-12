package dev.starter;

import java.util.Map;

import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

// No database in this project (workspace parameter "Database: None"). Adding one later:
// spring-boot-starter-jdbc + org.postgresql:postgresql in pom.xml, spring.datasource.* settings.
@RestController
class DbController {
    @GetMapping("/api/db")
    Map<String, String> db() {
        return Map.of("database", "none");
    }
}
