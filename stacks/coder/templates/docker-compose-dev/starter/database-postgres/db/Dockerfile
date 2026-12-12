# Database migrations (Liquibase): the compose service "migrate" runs `update` and exits; the
# backend starts only after it succeeded. The changelogs are built into the image, so the same
# image migrates any host. Liquibase 5 ships without JDBC drivers — lpm adds the PostgreSQL one.
# License: Liquibase 5 = Functional Source License (use for your own apps is fine; the 4.x line
# was Apache 2.0) — the changelogs work with both, only the tag below would change.
FROM liquibase/liquibase:5.0-alpine
RUN lpm add postgresql@42.7.13 --global
ENV LIQUIBASE_SEARCH_PATH=/liquibase/changelog \
    LIQUIBASE_COMMAND_CHANGELOG_FILE=changelog.yaml \
    LIQUIBASE_ANALYTICS_ENABLED=false
COPY changelog.yaml /liquibase/changelog/
COPY changelog/ /liquibase/changelog/changelog/
CMD ["update"]
