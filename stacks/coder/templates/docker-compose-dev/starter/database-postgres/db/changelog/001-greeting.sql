--liquibase formatted sql

-- Schema changes = a NEW changeset (here or in a new file 002-...sql); never edit one that has
-- already run — Liquibase stops with a checksum error.

--changeset starter:1
CREATE TABLE greeting (
    id      serial PRIMARY KEY,
    message text NOT NULL
);
INSERT INTO greeting (message) VALUES ('Hello from the database (Liquibase changeset starter:1)');
--rollback DROP TABLE greeting;
