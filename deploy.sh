#!/usr/bin/env bash
set -Eeuo pipefail
cd -- "$(dirname -- "$0")"
umask 077
fail() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
# Ignore empty or unresolved Azure macro values; Compose then reads local .env.
for key in POSTGRES_PASSWORD MODEL_FILE JOB_HUNTER_TIMEZONE LLAMA_CONTEXT_SIZE LLAMA_THREADS LLAMA_GPU_LAYERS LLAMA_IMAGE LLAMA_CUDA_IMAGE OLLAMA_IMAGE N8N_PORT LLAMA_PORT OLLAMA_PORT COMPOSE_PROJECT_NAME; do
  value=${!key-}
  if [[ -z "$value" || "$value" == '$('*')' ]]; then unset "$key"; fi
done
unset key value
gpu=0; restore=0; ollama=0; init_workflows=0; repair=0
for arg in "$@"; do
  case "$arg" in
    --gpu) gpu=1 ;;
    --restore) restore=1 ;;
    --ollama) ollama=1 ;;
    --pdf) : ;; # Compatibility: PDF services are now installed by default.
    --repair-credential) repair=1 ;;
    --init-workflows) init_workflows=1 ;;
    --help|-h) echo 'Usage: bash deploy.sh [--gpu] [--restore] [--ollama] [--pdf] [--init-workflows|--repair-credential]'; exit 0 ;;
    *) fail "Unknown option: $arg" ;;
  esac
done
if (( restore + init_workflows + repair > 1 )); then
  fail 'Select only one of --restore, --init-workflows and --repair-credential'
fi
if (( init_workflows || repair )); then
  [[ -s scripts/bootstrap-n8n.cjs ]] || fail 'Missing scripts/bootstrap-n8n.cjs'
  for file in 00-orchestrator.json 01-collector.json 02-details-fetcher.json 03-job-analyzer.json 04-application-generator.json; do
    [[ -s "workflows/$file" ]] || fail "Missing workflow: $file"
  done
fi
command -v docker >/dev/null || fail 'Docker is required'
command -v curl >/dev/null || fail 'curl is required'
[[ -f compose.yaml ]] || fail 'compose.yaml not found'
docker compose version >/dev/null || fail 'Install the Docker Compose v2 plugin'
docker info >/dev/null || fail 'Docker daemon is unavailable or access denied'
project="${COMPOSE_PROJECT_NAME:-job-hunter}"
c=(docker compose -p "$project" -f compose.yaml)
existing=$(docker ps -aq --filter "label=com.docker.compose.project=$project") ||
  fail 'Cannot inspect Docker project ownership'
while IFS= read -r container; do
  [[ -n "$container" ]] || continue
  workdir=$(docker inspect --format '{{ index .Config.Labels "com.docker.compose.project.working_dir" }}' "$container") ||
    fail 'Cannot inspect an existing project container'
  [[ "$workdir" == "$PWD" ]] ||
    fail 'Compose project is in use by another checkout. Set a distinct COMPOSE_PROJECT_NAME and host ports.'
done <<< "$existing"
if (( gpu )); then
  export LLAMA_GPU_LAYERS="${LLAMA_GPU_LAYERS:-99}"
  c+=(-f compose.gpu.yaml)
fi
if (( ollama )); then c+=(--profile ollama); fi
mkdir -p cv models
mkdir -p -m 700 applications
if (( restore )); then
  [[ -f migration/COMPLETE && -s migration/n8n.tar.gz && -s migration/jobhunter.dump && -s migration/.env ]] || fail 'Incomplete migration directory'
  [[ ! -e migration/RESTORED ]] || fail 'Migration already restored. Run without --restore.'
  command -v sha256sum >/dev/null || fail 'sha256sum is required to verify transfer identity'
  transfer_id=$(sha256sum migration/n8n.tar.gz migration/jobhunter.dump migration/.env | sha256sum | cut -d ' ' -f1)
  [[ "$transfer_id" =~ ^[a-f0-9]{64}$ ]] || fail 'Cannot fingerprint transfer files'
  if [[ -e .env ]]; then cmp -s .env migration/.env || fail 'Existing .env differs from the original backup'; else cp migration/.env .env; fi
  if [[ -e migration/RESTORE_IN_PROGRESS ]]; then
    [[ $(cat migration/RESTORE_IN_PROGRESS) == "$project:$transfer_id" ]] ||
      fail 'Restore project or archives changed after the first attempt'
    [[ -z $("${c[@]}" ps -aq n8n) ]] || fail 'Inspect the existing n8n container before resuming the transfer'
  else
    [[ -z $("${c[@]}" ps -aq n8n postgres) ]] ||
      fail 'Restore requires a clean target without existing n8n/postgres containers'
    command -v python3 >/dev/null || fail 'python3 is required to validate the n8n archive'
    python3 - migration/n8n.tar.gz <<'PY' || fail 'Invalid n8n transfer archive. Use the original local transfer files.'
import sys
import tarfile
from pathlib import PurePosixPath

try:
    with tarfile.open(sys.argv[1], "r:gz") as archive:
        for member in archive:
            path = PurePosixPath(member.name)
            if path.is_absolute() or ".." in path.parts or not (member.isfile() or member.isdir()):
                sys.exit(1)
except (OSError, tarfile.TarError):
    sys.exit(1)
PY
    "${c[@]}" run --rm --no-deps --user 0:0 --entrypoint sh n8n -ec 'test -z "$(ls -A /home/node/.n8n)"' ||
      fail 'Target n8n volume is not empty'
    (set -o noclobber; printf '%s\n' "$project:$transfer_id" > migration/RESTORE_IN_PROGRESS) ||
      fail 'Could not claim this restore'
  fi
  if [[ -d migration/cv ]]; then cp -an migration/cv/. cv/; fi
  if [[ -d migration/models ]]; then cp -an migration/models/. models/; fi
elif [[ -e migration/RESTORE_IN_PROGRESS && ! -e migration/RESTORED ]]; then
  fail 'A transfer is in progress. Resume it with --restore before deploying.'
elif [[ -z ${POSTGRES_PASSWORD:-} ]] && { [[ ! -e .env ]] || grep -qx "POSTGRES_PASSWORD=" .env; }; then
  volumes=$(docker volume ls -q --filter "label=com.docker.compose.project=$project" --filter label=com.docker.compose.volume=postgres_data) ||
    fail 'Cannot inspect PostgreSQL volumes'
  [[ -z "$volumes" ]] || fail 'PostgreSQL storage already exists. Restore its original POSTGRES_PASSWORD in .env before deploying.'
  command -v openssl >/dev/null || fail 'openssl is required to generate a password'
  password=$(openssl rand -hex 32) || fail 'Could not generate PostgreSQL password'
  if [[ -e .env ]]; then
    chmod 600 .env || fail 'Cannot protect .env (expected permissions 600)'
    sed -i "s/^POSTGRES_PASSWORD=$/POSTGRES_PASSWORD=$password/" .env || fail 'Cannot set PostgreSQL password in .env'
  else
    (set -o noclobber; printf 'POSTGRES_PASSWORD=%s\n' "$password" > .env) ||
      fail 'Cannot create .env. If another deployment created it, rerun with the existing file.'
  fi
  unset password
fi
if [[ -e .env ]]; then chmod 600 .env || fail 'Cannot protect .env (expected permissions 600)'; fi
# Resolve the model path using Compose itself, including .env overrides.
command -v python3 >/dev/null || fail 'python3 is required'
model_path=$("${c[@]}" config --format json | python3 -c 'import json,sys; c=json.load(sys.stdin)["services"]["llama-cpp"]["command"]; print(c[c.index("-m")+1])') || fail 'Check .env and run docker compose config --quiet to diagnose Compose configuration'
[[ "$model_path" == /models/* && -f "models/${model_path#/models/}" && -s "models/${model_path#/models/}" ]] || fail "Copy the configured GGUF model into models/: $model_path"
"${c[@]}" config --quiet
"${c[@]}" up -d --wait --wait-timeout 180 postgres || fail 'Could not start postgres; inspect docker compose -p job-hunter logs postgres'
for ((i=0;i<60;i++)); do
  if "${c[@]}" exec -T postgres pg_isready -h 127.0.0.1 -U jobhunter -d jobhunter >/dev/null 2>&1; then break; fi
  (( i < 59 )) || fail 'PostgreSQL is not ready'
  sleep 2
done
"${c[@]}" exec -T postgres sh -ec '
  PGPASSWORD="$POSTGRES_PASSWORD" psql -X -w -h 127.0.0.1 -U jobhunter -d jobhunter -Atqc "SELECT 1"
' >/dev/null || fail 'PostgreSQL authentication failed. Verify .env contains the original password for this volume.'
if (( restore )); then
  checkpoint=$("${c[@]}" exec -T postgres psql -X -U jobhunter -d jobhunter -Atqc +    "SELECT to_regclass('public.job_hunter_restore_checkpoint') IS NOT NULL")
  if [[ "$checkpoint" == t ]]; then
    saved_id=$("${c[@]}" exec -T postgres psql -X -U jobhunter -d jobhunter -Atqc +      'SELECT transfer_id FROM public.job_hunter_restore_checkpoint')
    [[ "$saved_id" == "$transfer_id" ]] || fail 'The database checkpoint belongs to a different transfer'
  else
    count=$("${c[@]}" exec -T postgres psql -X -U jobhunter -d jobhunter -Atqc +      "SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname !~ '^pg_' AND c.relkind IN ('r','p','v','m','S','f')")
    [[ "$count" == 0 ]] || fail 'Target database is not empty'
    "${c[@]}" exec -T postgres pg_restore --list < migration/jobhunter.dump >/dev/null ||
      fail 'Cannot read the PostgreSQL transfer archive'
    {
      "${c[@]}" exec -T postgres pg_restore --no-acl --exit-on-error --file=- < migration/jobhunter.dump ||
        { printf '\nSELECT 1/0;\n'; exit 1; }
      printf '\nCREATE TABLE public.job_hunter_restore_checkpoint(transfer_id text NOT NULL);\n'
      printf "INSERT INTO public.job_hunter_restore_checkpoint VALUES ('%s');\n" "$transfer_id"
    } | "${c[@]}" exec -T postgres psql -X -U jobhunter -d jobhunter -v ON_ERROR_STOP=1 --single-transaction -f - ||
      fail 'PostgreSQL restore failed and was rolled back'
  fi
  "${c[@]}" run --rm --no-deps --user 0:0 -v "$PWD/migration:/transfer:ro" --entrypoint sh n8n -ec '
    stage=$(mktemp -d)
    tar -xzf /transfer/n8n.tar.gz -C "$stage"
    test -s "$stage/database.sqlite"
    cp -a "$stage/." /home/node/.n8n/
    chown -R 1000:1000 /home/node/.n8n
  ' || fail 'n8n restore failed. Keep the same archives and resume with --restore.'
  touch migration/RESTORED
  "${c[@]}" exec -T postgres psql -X -U jobhunter -d jobhunter -v ON_ERROR_STOP=1 +    -c 'DROP TABLE public.job_hunter_restore_checkpoint'
else
  [[ -s database/init.sql ]] || fail 'database/init.sql not found'
  count=$("${c[@]}" exec -T postgres psql -X -U jobhunter -d jobhunter -Atc "SELECT count(*) FROM information_schema.tables WHERE table_schema='public' AND table_type='BASE TABLE'")
  expected=$("${c[@]}" exec -T postgres psql -X -U jobhunter -d jobhunter -Atc "SELECT count(*) FROM information_schema.tables WHERE table_schema='public' AND table_name IN ('jobs','job_analysis','candidate_profiles') AND table_type='BASE TABLE'")
  if [[ "$count" == 0 ]]; then
    echo 'Initializing PostgreSQL schema...'
    "${c[@]}" exec -T postgres psql -X -U jobhunter -d jobhunter -v ON_ERROR_STOP=1 --single-transaction < database/init.sql
  elif [[ "$expected" == 3 ]]; then
    echo 'Existing Job Hunter tables found; applying applicable migrations.'
  else
    fail 'Nonempty database with incomplete Job Hunter schema; inspect manually.'
  fi
fi
for migration in database/migrations/*.sql; do
  [[ -f "$migration" ]] || continue
  version=${migration##*/}
  [[ "$version" =~ ^[0-9]+_[a-z_]+\.sql$ ]] || fail "Invalid migration filename: $version"
  {
    printf '\set version %s\n' "$version"
    cat <<'SQL'
SELECT pg_advisory_xact_lock(hashtext('job-hunter-schema'));
CREATE TABLE IF NOT EXISTS public.schema_migrations (
  version text PRIMARY KEY, applied_at timestamptz NOT NULL DEFAULT now()
);
SELECT NOT EXISTS (SELECT FROM public.schema_migrations WHERE version=:'version') AS apply
\gset
\if :apply
SQL
    cat "$migration"
    cat <<'SQL'
INSERT INTO public.schema_migrations(version) VALUES (:'version');
\endif
SQL
  } | "${c[@]}" exec -T postgres psql -X -U jobhunter -d jobhunter -v ON_ERROR_STOP=1 --single-transaction -f - ||
    fail "Migration failed: $migration. Review the PostgreSQL error above before retrying."
done
"${c[@]}" up -d --wait --wait-timeout 180 llama-cpp || fail 'Could not start llama-cpp; inspect docker compose -p job-hunter logs llama-cpp'
endpoint=$("${c[@]}" port llama-cpp 8080)
for ((i=0;i<120;i++)); do
  if curl -fsS --max-time 3 "http://$endpoint/health" >/dev/null 2>&1; then break; fi
  (( i < 119 )) || fail 'llama.cpp is not ready; inspect its container logs'
  sleep 3
done
if (( ollama )); then
  "${c[@]}" up -d --wait --wait-timeout 180 ollama || fail 'Could not start ollama; inspect docker compose -p job-hunter logs ollama'
fi
"${c[@]}" up -d --wait --wait-timeout 180 cvedit || fail 'Could not build or start CVEdit from the pinned GitHub revision'
"${c[@]}" up -d --wait --wait-timeout 180 n8n || fail 'Could not start n8n; inspect docker compose -p job-hunter logs n8n'
endpoint_n8n=$("${c[@]}" port n8n 5678)
for ((i=0;i<90;i++)); do
  if curl -fsS --max-time 3 "http://$endpoint_n8n/healthz/readiness" >/dev/null 2>&1; then break; fi
  (( i < 89 )) || fail 'n8n is not ready; inspect its container logs'
  sleep 2
done
if (( init_workflows || repair )) ||
  "${c[@]}" exec -T -u node n8n test -f /home/node/.n8n/job-hunter-bootstrap.json; then
  (
    stage=$("${c[@]}" exec -T -u node n8n mktemp -d /tmp/job-hunter-import.XXXXXX) ||
      fail 'Could not stage n8n workflow files'
    trap '"${c[@]}" exec -T -u node n8n rm -rf -- "$stage" >/dev/null' EXIT
    for file in 00-orchestrator.json 01-collector.json 02-details-fetcher.json 03-job-analyzer.json 04-application-generator.json; do
      "${c[@]}" exec -T -u node n8n sh -c 'umask 077; cat > "$1"' sh "$stage/$file" < "workflows/$file" ||
        fail "Could not stage $file"
    done
    mode=check
    if (( init_workflows )); then mode=install; fi
    if (( repair )); then mode=repair; fi
    bootstrap_source=$(cat scripts/bootstrap-n8n.cjs)
    if (( repair )); then
      "${c[@]}" exec -T -u node n8n node --disable-warning=ExperimentalWarning -e "$bootstrap_source" "$stage" repair-preflight </dev/null
    fi
    runtime_password=
    if [[ "$mode" != check ]] || (( restore )); then
      command -v openssl >/dev/null || fail 'openssl is required for the workflow role'
      runtime_password=$("${c[@]}" exec -T postgres sh -ec '
        printf "job-hunter-runtime:v1:%s" "$POSTGRES_PASSWORD"
      ' | openssl dgst -sha256 -r | cut -d ' ' -f1)
      [[ "$runtime_password" =~ ^[a-f0-9]{64}$ ]] || fail 'Unable to derive password for the workflow role'
      {
        printf "\\set runtime_password '%s'\n\\set repair '%s'\n" "$runtime_password" "$repair"
        cat database/runtime-role.sql
      } | "${c[@]}" exec -T postgres psql -X -q -v ON_ERROR_STOP=1 -U jobhunter -d jobhunter >/dev/null 2>&1 ||
        fail 'Cannot provision the workflow database role. Check the PostgreSQL bootstrap account and schema.'
    fi
    printf '%s\n' "$runtime_password" |
      "${c[@]}" exec -T -u node n8n node --disable-warning=ExperimentalWarning -e "$bootstrap_source" "$stage" "$mode"
  )
fi
"${c[@]}" ps
printf '\nJob Hunter services are running.\nn8n: http://%s\nllama.cpp: http://%s\n' "$endpoint_n8n" "$endpoint"
