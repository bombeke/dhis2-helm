#!/bin/sh
# Init container: wait for the database, apply schema.sql, and assemble the
# pg_featureserv config file with the connection string read from the Secret.
set -eu

CONF_DIR=${CONF_DIR:?}
SECRET_DIR=${SECRET_DIR:?}
RUNTIME_DIR=${RUNTIME_DIR:?}

# Quote a libpq keyword value: backslash and single quote are escaped.
pq_quote() {
  printf "'%s'" "$(printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e "s/'/\\\\'/g")"
}

if [ -f "$SECRET_DIR/uri" ]; then
  CONN=$(cat "$SECRET_DIR/uri")
else
  CONN="host=$(pq_quote "$DB_HOST") port=$DB_PORT dbname=$(pq_quote "$DB_NAME") user=$(pq_quote "$DB_USER") password=$(pq_quote "$(cat "$SECRET_DIR/password")") sslmode=$DB_SSLMODE application_name=geoservice"
fi

echo "Waiting for the database (up to ${DB_WAIT_TIMEOUT}s)..."
deadline=$(( $(date +%s) + DB_WAIT_TIMEOUT ))
until psql "$CONN" -qAtX -c 'SELECT 1' >/dev/null 2>/tmp/psql.err; do
  if [ "$(date +%s)" -ge "$deadline" ]; then
    echo "Database not reachable after ${DB_WAIT_TIMEOUT}s:" >&2
    cat /tmp/psql.err >&2
    exit 1
  fi
  sleep 3
done

if [ "${SCHEMA_ENABLED:-false}" = "true" ]; then
  echo "Applying schema.sql..."
  # "already exists, skipping" notices on every start are noise; keep warnings.
  PGOPTIONS='-c client_min_messages=warning' \
    psql "$CONN" -X -q -v ON_ERROR_STOP=1 --single-transaction -f "$CONF_DIR/schema.sql"
  echo "Schema is up to date."
fi

# TOML basic string: escape backslash and double quote.
umask 077
{
  cat "$CONF_DIR/config.toml"
  printf 'DbConnection = "%s"\n' "$(printf '%s' "$CONN" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')"
} > "$RUNTIME_DIR/config.toml"
echo "Wrote $RUNTIME_DIR/config.toml"
