{{- define "geoservice.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "geoservice.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{- define "geoservice.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/* Pods carrying this label may reach the HTTP port when networkPolicy.allowExternal is false. */}}
{{- define "geoservice.clientLabel" -}}
{{- printf "%s-client" (include "geoservice.fullname" .) | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "geoservice.labels" -}}
helm.sh/chart: {{ include "geoservice.chart" . }}
{{ include "geoservice.selectorLabels" . }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- with .Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end }}

{{- define "geoservice.selectorLabels" -}}
app.kubernetes.io/name: {{ include "geoservice.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: featureserv
{{- end }}

{{- define "geoservice.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "geoservice.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{- define "geoservice.image" -}}
{{- if .Values.image.digest }}
{{- printf "%s/%s@%s" .Values.image.registry .Values.image.repository .Values.image.digest }}
{{- else }}
{{- printf "%s/%s:%s" .Values.image.registry .Values.image.repository .Values.image.tag }}
{{- end }}
{{- end }}

{{- define "geoservice.initImage" -}}
{{- printf "%s/%s:%s" .Values.initImage.registry .Values.initImage.repository .Values.initImage.tag }}
{{- end }}

{{/* Paths. */}}
{{- define "geoservice.confDir" -}}/etc/geoservice/conf{{- end }}
{{- define "geoservice.secretDir" -}}/etc/geoservice/secrets{{- end }}
{{- define "geoservice.tlsDir" -}}/etc/geoservice/tls{{- end }}
{{/* The assembled config.toml: config from the ConfigMap plus the connection
string from the Secret, written by the init container. */}}
{{- define "geoservice.runtimeDir" -}}/etc/geoservice/runtime{{- end }}

{{/* The chart's own Secret is needed only for an inline password. */}}
{{- define "geoservice.createSecret" -}}
{{- if and (not .Values.database.uriSecret.name) (not .Values.database.existingSecret) }}true{{ end }}
{{- end }}

{{/* The Secret volume, projected so the file is always `uri` or `password`. */}}
{{- define "geoservice.secretVolume" -}}
{{- $db := .Values.database -}}
- name: secrets
  secret:
    defaultMode: 0440
    {{- if $db.uriSecret.name }}
    secretName: {{ $db.uriSecret.name }}
    items:
      - key: {{ $db.uriSecret.key }}
        path: uri
    {{- else if $db.existingSecret }}
    secretName: {{ $db.existingSecret }}
    items:
      - key: {{ $db.existingSecretPasswordKey }}
        path: password
    {{- else }}
    secretName: {{ include "geoservice.fullname" . }}
    items:
      - key: password
        path: password
    {{- end }}
{{- end }}

{{- define "geoservice.caEnv" -}}
{{- if .Values.database.tls.existingSecret }}
- name: PGSSLROOTCERT
  value: {{ include "geoservice.tlsDir" . }}/{{ .Values.database.tls.caKey }}
{{- end }}
{{- end }}

{{- define "geoservice.basePath" -}}
{{- $p := .Values.featureserv.basePath | default "/" -}}
{{- if not (hasPrefix "/" $p) }}{{ $p = printf "/%s" $p }}{{ end -}}
{{- $p -}}
{{- end }}

{{/* Explicit urlBase > first ingress host > empty (derived per request). */}}
{{- define "geoservice.urlBase" -}}
{{- if .Values.featureserv.urlBase -}}
{{- .Values.featureserv.urlBase -}}
{{- else if and .Values.ingress.enabled .Values.ingress.hosts -}}
{{- $host := (index .Values.ingress.hosts 0).host -}}
{{- $scheme := ternary "https" "http" (or (not (empty .Values.ingress.tls)) (not (empty .Values.ingress.certIssuer))) -}}
{{- printf "%s://%s%s" $scheme $host (include "geoservice.basePath" .) -}}
{{- end -}}
{{- end }}

{{- define "geoservice.qualifiedTable" -}}
{{- printf "%s.%s" .Values.schema.schema .Values.schema.table }}
{{- end }}

{{/*
config.toml without DbConnection. [Database] is the last table on purpose:
the init container appends the DbConnection key, which therefore lands in it.
Strings go through toJson, whose escaping is valid TOML basic-string escaping.
*/}}
{{- define "geoservice.configToml" -}}
{{- $f := .Values.featureserv -}}
{{- $includes := $f.tableIncludes | default (list (include "geoservice.qualifiedTable" .)) -}}
# Managed by the geoservice chart; change `featureserv` in values.yaml instead.

[Server]
HttpHost = "0.0.0.0"
HttpPort = {{ int .Values.service.port }}
{{- with (include "geoservice.urlBase" .) }}
UrlBase = {{ . | toJson }}
{{- end }}
BasePath = {{ include "geoservice.basePath" . | toJson }}
CORSOrigins = {{ $f.corsOrigins | toJson }}
Debug = {{ $f.debug }}
AssetsPath = "/assets"
ReadTimeoutSec = {{ int $f.readTimeoutSec }}
WriteTimeoutSec = {{ int $f.writeTimeoutSec }}

[Paging]
LimitDefault = {{ int $f.limitDefault }}
LimitMax = {{ int $f.limitMax }}

[Metadata]
Title = {{ $f.title | toJson }}
Description = {{ $f.description | toJson }}
{{- with $f.basemapUrl }}

[Website]
BasemapUrl = {{ . | toJson }}
{{- end }}

[Database]
DbPoolMaxConnLifeTime = {{ $f.poolMaxConnLifeTime | toJson }}
DbPoolMaxConns = {{ int $f.poolMaxConns }}
TableIncludes = {{ $includes | toJson }}
TableExcludes = {{ $f.tableExcludes | default list | toJson }}
FunctionIncludes = {{ $f.functionIncludes | default list | toJson }}
{{- end }}

{{/* Column types the schema step accepts, mapped to their SQL spelling. */}}
{{- define "geoservice.columnTypes" -}}
{{- dict
  "text" "TEXT" "varchar" "VARCHAR" "bigint" "BIGINT" "integer" "INTEGER"
  "smallint" "SMALLINT" "double precision" "DOUBLE PRECISION" "real" "REAL"
  "numeric" "NUMERIC" "boolean" "BOOLEAN" "date" "DATE"
  "timestamp" "TIMESTAMP" "timestamptz" "TIMESTAMPTZ" "jsonb" "JSONB"
  "uuid" "UUID" | toJson -}}
{{- end }}

{{- define "geoservice.identRegex" -}}^[a-z_][a-z0-9_]*${{- end }}

{{/*
The schema step. Every statement is idempotent, and the whole file runs in one
transaction (psql --single-transaction) behind an advisory lock, so pods
starting together apply it once and the rest find nothing to do.
Identifiers are validated against geoservice.identRegex before they get here,
so double-quoting them is sufficient.
*/}}
{{- define "geoservice.schemaSql" -}}
{{- $s := .Values.schema -}}
{{- $types := include "geoservice.columnTypes" . | fromJson -}}
{{- $sch := $s.schema -}}
{{- $tbl := $s.table -}}
{{- $qt := printf "\"%s\".\"%s\"" $sch $tbl -}}
-- Managed by the geoservice chart: rendered from `schema` in values.yaml and
-- applied by the init container of every pod, before pg_featureserv starts.

-- Held until COMMIT: pods starting together apply this one at a time.
DO $$ BEGIN PERFORM pg_advisory_xact_lock(hashtext('geoservice:{{ $sch }}.{{ $tbl }}')); END $$;

{{- if $s.createExtension }}

CREATE EXTENSION IF NOT EXISTS postgis;
{{- end }}
{{- if ne $sch "public" }}

CREATE SCHEMA IF NOT EXISTS "{{ $sch }}";
{{- end }}

-- Resolve geometry and the ST_* functions wherever PostGIS is installed, for
-- the rest of this transaction.
DO $$
DECLARE
  postgis_schema text;
BEGIN
  SELECT n.nspname INTO postgis_schema
    FROM pg_extension e JOIN pg_namespace n ON n.oid = e.extnamespace
   WHERE e.extname = 'postgis';
  IF postgis_schema IS NULL THEN
    RAISE EXCEPTION 'PostGIS is not installed in database %; install it, or set schema.createExtension', current_database();
  END IF;
  PERFORM set_config('search_path', format('%I, %I, pg_catalog', '{{ $sch }}', postgis_schema), true);
END $$;

CREATE TABLE IF NOT EXISTS {{ $qt }} (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    settlement TEXT,
    latitude DOUBLE PRECISION,
    longitude DOUBLE PRECISION,
    geom geometry(Point, 4326)
);

-- The required columns, for a table that existed before this chart.
ALTER TABLE {{ $qt }}
    ADD COLUMN IF NOT EXISTS settlement TEXT,
    ADD COLUMN IF NOT EXISTS latitude DOUBLE PRECISION,
    ADD COLUMN IF NOT EXISTS longitude DOUBLE PRECISION,
    ADD COLUMN IF NOT EXISTS geom geometry(Point, 4326);
{{- range $s.columns }}
{{- if .renamedFrom }}

-- {{ .renamedFrom }} -> {{ .name }}, only while the old name exists and the new does not.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.columns
              WHERE table_schema = '{{ $sch }}' AND table_name = '{{ $tbl }}' AND column_name = '{{ .renamedFrom }}')
     AND NOT EXISTS (SELECT 1 FROM information_schema.columns
              WHERE table_schema = '{{ $sch }}' AND table_name = '{{ $tbl }}' AND column_name = '{{ .name }}') THEN
    ALTER TABLE {{ $qt }} RENAME COLUMN "{{ .renamedFrom }}" TO "{{ .name }}";
    ALTER INDEX IF EXISTS "{{ $sch }}"."{{ $tbl }}_{{ .renamedFrom }}_idx" RENAME TO "{{ $tbl }}_{{ .name }}_idx";
  END IF;
END $$;
{{- end }}
{{- end }}
{{- if $s.columns }}

ALTER TABLE {{ $qt }}
{{- range $i, $c := $s.columns }}
    ADD COLUMN IF NOT EXISTS "{{ $c.name }}" {{ get $types (lower ($c.type | default "text")) }}{{ if lt (add1 $i) (len $s.columns) }},{{ else }};{{ end }}
{{- end }}
{{- end }}

CREATE INDEX IF NOT EXISTS "{{ $tbl }}_geom_idx" ON {{ $qt }} USING GIST (geom);
{{- range $s.columns }}
{{- if .index }}
CREATE INDEX IF NOT EXISTS "{{ $tbl }}_{{ .name }}_idx" ON {{ $qt }} ("{{ .name }}");
{{- end }}
{{- end }}

-- geom follows longitude/latitude. A column DEFAULT cannot reference other
-- columns, so a trigger does it: on insert, and on any update of either.
CREATE OR REPLACE FUNCTION "{{ $sch }}"."{{ $tbl }}_set_geom"() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.longitude IS NOT NULL AND NEW.latitude IS NOT NULL THEN
    NEW.geom := ST_SetSRID(ST_MakePoint(NEW.longitude, NEW.latitude), 4326);
  END IF;
  RETURN NEW;
END $$;

-- Pin the function's search_path to PostGIS's schema, so it does not depend on
-- the search_path of whoever inserts.
DO $$
DECLARE
  postgis_schema text;
BEGIN
  SELECT n.nspname INTO postgis_schema
    FROM pg_extension e JOIN pg_namespace n ON n.oid = e.extnamespace
   WHERE e.extname = 'postgis';
  EXECUTE format('ALTER FUNCTION %I.%I() SET search_path = %I, pg_catalog',
                 '{{ $sch }}', '{{ $tbl }}_set_geom', postgis_schema);
END $$;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_trigger
                  WHERE tgrelid = '{{ $qt }}'::regclass AND tgname = '{{ $tbl }}_set_geom') THEN
    CREATE TRIGGER "{{ $tbl }}_set_geom"
      BEFORE INSERT OR UPDATE OF longitude, latitude ON {{ $qt }}
      FOR EACH ROW EXECUTE FUNCTION "{{ $sch }}"."{{ $tbl }}_set_geom"();
  END IF;
END $$;
{{- if $s.backfillGeom }}

UPDATE {{ $qt }}
   SET geom = ST_SetSRID(ST_MakePoint(longitude, latitude), 4326)
 WHERE geom IS NULL
   AND longitude IS NOT NULL
   AND latitude IS NOT NULL;
{{- end }}
{{- range $s.grantSelectTo }}

GRANT USAGE ON SCHEMA "{{ $sch }}" TO "{{ . }}";
GRANT SELECT ON {{ $qt }} TO "{{ . }}";
{{- end }}
{{- end }}

{{- define "geoservice.validate" -}}
{{- $db := .Values.database -}}
{{- if not $db.uriSecret.name -}}
{{- if not $db.host -}}
{{- fail "set database.host (or database.uriSecret.name): the geoservice needs an existing PostGIS database" -}}
{{- end -}}
{{- if and $db.existingSecret $db.password -}}
{{- fail "set database.password or database.existingSecret, not both" -}}
{{- end -}}
{{- if and (not $db.existingSecret) (not $db.password) -}}
{{- fail "set database.password, database.existingSecret or database.uriSecret.name" -}}
{{- end -}}
{{- if not (has $db.sslMode (list "disable" "allow" "prefer" "require" "verify-ca" "verify-full")) -}}
{{- fail "database.sslMode must be one of disable, allow, prefer, require, verify-ca, verify-full" -}}
{{- end -}}
{{- end -}}
{{- if .Values.schema.enabled -}}
{{- $s := .Values.schema -}}
{{- $re := include "geoservice.identRegex" . -}}
{{- $types := include "geoservice.columnTypes" . | fromJson -}}
{{- $reserved := list "id" "settlement" "latitude" "longitude" "geom" -}}
{{- range $what, $v := dict "schema.schema" $s.schema "schema.table" $s.table -}}
{{- if not (regexMatch $re (toString $v)) -}}
{{- fail (printf "%s %q must be a lower-case identifier matching %s" $what $v $re) -}}
{{- end -}}
{{- end -}}
{{- if gt (len $s.table) 54 -}}
{{- fail (printf "schema.table %q is longer than 54 characters: its index and trigger names would exceed PostgreSQL's 63" $s.table) -}}
{{- end -}}
{{- $seen := list -}}
{{- range $s.columns -}}
{{- if not (kindIs "map" .) -}}
{{- fail "each schema.columns entry must be a map with at least `name`" -}}
{{- end -}}
{{- $n := toString (.name | default "") -}}
{{- if not (regexMatch $re $n) -}}
{{- fail (printf "schema.columns: name %q must be a lower-case identifier matching %s" $n $re) -}}
{{- end -}}
{{- if has $n $reserved -}}
{{- fail (printf "schema.columns: %q is one of the chart's required columns (%s); it is always present" $n (join ", " $reserved)) -}}
{{- end -}}
{{- if has $n $seen -}}
{{- fail (printf "schema.columns: %q is listed twice" $n) -}}
{{- end -}}
{{- $seen = append $seen $n -}}
{{- if not (hasKey $types (lower (.type | default "text"))) -}}
{{- fail (printf "schema.columns: %q has type %q; use one of: %s" $n .type (join ", " (keys $types | sortAlpha))) -}}
{{- end -}}
{{- with .renamedFrom -}}
{{- if or (not (regexMatch $re (toString .))) (has (toString .) $reserved) -}}
{{- fail (printf "schema.columns: %q renamedFrom %q must be a lower-case identifier and not a required column" $n .) -}}
{{- end -}}
{{- end -}}
{{- if and .index (gt (len (printf "%s_%s_idx" $s.table $n)) 63) -}}
{{- fail (printf "schema.columns: the index name %s_%s_idx exceeds 63 characters" $s.table $n) -}}
{{- end -}}
{{- end -}}
{{- range $s.grantSelectTo -}}
{{- if not (regexMatch "^[A-Za-z_][A-Za-z0-9_-]*$" (toString .)) -}}
{{- fail (printf "schema.grantSelectTo: %q is not a valid role name" .) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end }}
