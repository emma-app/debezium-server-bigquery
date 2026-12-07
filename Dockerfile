# Debezium 3.7.1.Final's CockroachDB connector writes TIMESTAMP and TIMESTAMPTZ
# values of incremental-snapshot rows as null and changes DECIMAL, JSONB and
# array values (debezium/dbz#3243). Upstream's 3.7 branch has the fix and the
# other fixes since 3.7.1, but no release yet, so the connector is built from a
# pinned commit of that branch against the same Debezium core as the rest of
# the image. Delete this stage and its two steps in the final stage once the
# Debezium BOM is on 3.7.2.Final.
FROM maven:3.9.11-eclipse-temurin-21 AS cockroachdb-connector
ARG CONNECTOR_COMMIT=f5785fd2a39224587aa44d5790d8887c0fdd7769
ARG CONNECTOR_SHA256=ecaaa0013c5415b717fbe24224fe348c606c59a6513608ed6fe57a2b6302e908
ARG DEBEZIUM_VERSION=3.7.1.Final
WORKDIR /connector
# The parent and the project are both 3.7.2-SNAPSHOT, which is not published.
RUN curl -fsSL -o source.tar.gz "https://github.com/debezium/debezium-connector-cockroachdb/archive/${CONNECTOR_COMMIT}.tar.gz" && \
    echo "${CONNECTOR_SHA256}  source.tar.gz" | sha256sum -c - && \
    tar -xzf source.tar.gz --strip-components=1 && rm source.tar.gz && \
    sed -i "s#<version>3.7.2-SNAPSHOT</version>#<version>${DEBEZIUM_VERSION}</version>#" pom.xml && \
    test "$(grep -c "<version>${DEBEZIUM_VERSION}</version>" pom.xml)" -ge 2
RUN mvn -B --no-transfer-progress package -DskipITs -Dcheckstyle.skip -Dformat.skip -Drevapi.skip -Dimpsort.skip && \
    cp "target/debezium-connector-cockroachdb-${DEBEZIUM_VERSION}.jar" "/connector/debezium-connector-cockroachdb-3.7-${CONNECTOR_COMMIT}.jar"

FROM maven:3.9.11-eclipse-temurin-21 AS builder
ARG RELEASE_VERSION=0.0.1-SNAPSHOT
RUN apt-get -qq update && apt-get -qq install -y --no-install-recommends unzip && rm -rf /var/lib/apt/lists/*

# Copy parent and module pom.xml files to cache dependencies
COPY pom.xml /app/
COPY debezium-server-bigquery-sinks/pom.xml /app/debezium-server-bigquery-sinks/
COPY debezium-server-bigquery-dist/pom.xml /app/debezium-server-bigquery-dist/
WORKDIR /app
RUN mvn dependency:go-offline -B -Drevision=${RELEASE_VERSION}

# Copy source and build
COPY . /app
RUN mvn clean package -Passembly -Dmaven.test.skip --quiet -Drevision=${RELEASE_VERSION}
RUN unzip /app/debezium-server-bigquery-dist/target/debezium-server-bigquery-dist-${RELEASE_VERSION}.zip -d appdist

FROM eclipse-temurin:21-jre

# Create non-root user and app directory skeleton
RUN groupadd -r debezium && useradd -r -g debezium -d /app debezium && \
    mkdir -p /app/conf /app/data && \
    chown -R debezium:debezium /app

# Copy distribution files and set ownership
COPY --from=builder --chown=debezium:debezium /app/appdist/debezium-server-bigquery/ /app/

# Swap the released CockroachDB connector for the one built above. The test
# fails the build if the dist moves off 3.7.1.Final, so the override can't
# outlive its reason.
RUN test -f /app/lib/io.debezium.debezium-connector-cockroachdb-3.7.1.Final.jar && \
    rm /app/lib/io.debezium.debezium-connector-cockroachdb-3.7.1.Final.jar
COPY --from=cockroachdb-connector --chown=debezium:debezium /connector/debezium-connector-cockroachdb-3.7-*.jar /app/lib/

# Ensure run.sh is executable
RUN chmod +x /app/run.sh

USER debezium
WORKDIR /app
EXPOSE 8080
VOLUME ["/app/conf", "/app/data"] 

ENTRYPOINT ["/app/run.sh"]