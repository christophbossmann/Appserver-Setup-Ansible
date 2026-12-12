# syntax=docker/dockerfile:1
# Build stage: Maven compiles and packages the jar (dependencies cached across builds).
FROM maven:3.10-eclipse-temurin-25-alpine AS build
WORKDIR /src
COPY pom.xml .
COPY src ./src
RUN --mount=type=cache,target=/root/.m2 mvn -q -B package -DskipTests

# Runtime stage: only a JRE and the jar — no Maven, no sources; runs as a non-root user.
FROM eclipse-temurin:25-jre-alpine
RUN addgroup -S app && adduser -S app -G app
WORKDIR /app
COPY --from=build /src/target/app.jar app.jar
USER app
EXPOSE 8000
ENTRYPOINT ["java", "-jar", "app.jar"]
