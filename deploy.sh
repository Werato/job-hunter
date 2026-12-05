#!/usr/bin/env bash
set -Eeuo pipefail
cd -- "$(dirname -- "$0")"
umask 077
fail() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
gpu=0; restore=0; ollama=0; init_workflows=0
for arg in "$@"; do
  case "$arg" in
    --gpu) gpu=1 ;;
    --restore) restore=1 ;;
    --ollama) ollama=1 ;;
    --init-workflows) init_workflows=1 ;;
    --help|-h) echo 'Usage: bash deploy.sh [--gpu] [--restore] [--ollama] [--init-workflows]'; exit 0 ;;
    *) fail "Unknown option: $arg" ;;
  esac
done
if (( restore && init_workflows )); then fail 'Do not combine --restore with --init-workflows'; fi
if (( init_workflows )); then
  for file in 01-collector.json 02-details-fetcher.json 03-job-analyzer.json 04-application-generator.json; do
    [[ -s "workflows/$file" ]] || fail "Missing workflow: $file"
  done
  echo 'WARNING: import can overwrite workflows with matching IDs. Use only for first installation.'
  read -r -p 'Type IMPORT to continue: ' confirm
  [[ "$confirm" == IMPORT ]] || fail 'Import cancelled'
fi
command -v docker >/dev/null || fail 'Docker is required'
command -v curl >/dev/null || fail 'curl is required'
[[ -f compose.yaml ]] || fail 'compose.yaml not found'
docker compose version >/dev/null
docker info >/dev/null || fail 'Docker daemon is unavailable or access denied'
c=(docker compose -p job-hunter -f compose.yaml)
if (( gpu )); then
  override=$(mktemp)
  trap 'rm -f -- "$override"' EXIT
  cat > "$override" <<'YAML'
services:
  llama-cpp:
    image: ghcr.io/ggml-org/llama.cpp:server-cuda
    deploy:
      resources:
        reservations:
          devices:
            - driver: nvidia
              count: all
              capabilities: [gpu]
    command:
      - -m
      - /models/Qwen3-4B-Instruct-2507-Q4_K_M.gguf
      - --host
      - 0.0.0.0
      - --port
      - '8080'
      - -c
      - '4096'
      - -t
      - '4'
      - -ngl
      - '99'
      - --parallel
      - '1'
      - --reasoning
      - 'off'
      - --skip-chat-parsing
YAML
  c+=(-f "$override")
fi
mkdir -p cv models
if (( restore )); then
  [[ -f migration/COMPLETE && -s migration/n8n.tar.gz && -s migration/jobhunter.dump && -s migration/.env ]] || fail 'Incomplete migration directory'
  [[ ! -e migration/RESTORED ]] || fail 'Migration already restored. Run without --restore.'
  if [[ -e .env ]]; then cmp -s .env migration/.env || fail 'Existing .env differs from the original backup'; else cp migration/.env .env; fi
  [[ -z $("${c[@]}" ps -aq n8n postgres) ]] || fail 'Restore requires a clean target without existing n8n/postgres containers'
  if [[ -d migration/cv ]]; then cp -an migration/cv/. cv/; fi
  if [[ -d migration/models ]]; then cp -an migration/models/. models/; fi
elif [[ ! -e .env ]]; then
  command -v openssl >/dev/null || fail 'openssl is required to generate a password'
  printf 'POSTGRES_PASSWORD=%s\n' "$(openssl rand -hex 32)" > .env
fi
chmod 600 .env
[[ -s models/Qwen3-4B-Instruct-2507-Q4_K_M.gguf ]] || fail 'Copy Qwen3-4B-Instruct-2507-Q4_K_M.gguf into models/'
"${c[@]}" config --quiet
if (( restore )); then
  "${c[@]}" run --rm --no-deps --user 0:0 --entrypoint sh n8n -ec 'test -z "$(ls -A /home/node/.n8n)"' || fail 'Target n8n volume is not empty'
fi
"${c[@]}" up -d --wait --wait-timeout 180 postgres
for ((i=0;i<60;i++)); do
  if "${c[@]}" exec -T postgres pg_isready -h 127.0.0.1 -U jobhunter -d jobhunter >/dev/null 2>&1; then break; fi
  (( i < 59 )) || fail 'PostgreSQL is not ready'
  sleep 2
done
if (( restore )); then
  count=$("${c[@]}" exec -T postgres psql -U jobhunter -d jobhunter -Atc "SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_toast%' AND n.nspname NOT LIKE 'pg_temp%' AND c.relkind IN ('r','p','v','m','S','f')")
  [[ "$count" == 0 ]] || fail 'Target database is not empty'
  "${c[@]}" exec -T postgres pg_restore -U jobhunter -d jobhunter --exit-on-error --single-transaction < migration/jobhunter.dump
  "${c[@]}" run --rm --no-deps --user 0:0 -v "$PWD/migration:/backup:ro" --entrypoint sh n8n -ec 'tar -xzf /backup/n8n.tar.gz -C /home/node/.n8n; chown -R 1000:1000 /home/node/.n8n'
  touch migration/RESTORED
else
  [[ -s database/init.sql ]] || fail 'database/init.sql not found'
  count=$("${c[@]}" exec -T postgres psql -X -U jobhunter -d jobhunter -Atc "SELECT count(*) FROM information_schema.tables WHERE table_schema='public' AND table_type='BASE TABLE'")
  expected=$("${c[@]}" exec -T postgres psql -X -U jobhunter -d jobhunter -Atc "SELECT count(*) FROM information_schema.tables WHERE table_schema='public' AND table_name IN ('jobs','job_analysis','candidate_profiles','cv_versions') AND table_type='BASE TABLE'")
  if [[ "$count" == 0 ]]; then
    echo 'Initializing PostgreSQL schema...'
    "${c[@]}" exec -T postgres psql -X -U jobhunter -d jobhunter -v ON_ERROR_STOP=1 --single-transaction < database/init.sql
  elif [[ "$expected" == 4 ]]; then
    echo 'Existing Job Hunter tables found; leaving schema unchanged.'
  else
    fail 'Nonempty database with incomplete Job Hunter schema; inspect manually.'
  fi
fi
"${c[@]}" up -d --wait --wait-timeout 180 llama-cpp
endpoint=$("${c[@]}" port llama-cpp 8080)
for ((i=0;i<120;i++)); do
  if curl -fsS --max-time 3 "http://$endpoint/health" >/dev/null 2>&1; then break; fi
  (( i < 119 )) || fail 'llama.cpp is not ready; inspect its container logs'
  sleep 3
done
if (( ollama )); then
  "${c[@]}" up -d --wait --wait-timeout 180 ollama
fi
"${c[@]}" up -d --wait --wait-timeout 180 n8n
endpoint_n8n=$("${c[@]}" port n8n 5678)
for ((i=0;i<90;i++)); do
  if curl -fsS --max-time 3 "http://$endpoint_n8n/healthz" >/dev/null 2>&1; then break; fi
  (( i < 89 )) || fail 'n8n is not ready; inspect its container logs'
  sleep 2
done
if (( init_workflows )); then
  echo 'Importing repository workflows (explicit first-install option)...'
  stage=$("${c[@]}" exec -T -u node n8n mktemp -d /tmp/job-hunter-import.XXXXXX)
  "${c[@]}" cp workflows/. "n8n:$stage/"
  "${c[@]}" exec -T -u node n8n n8n import:workflow --separate --input="$stage/"
  "${c[@]}" exec -T -u node n8n rm -rf "$stage"
fi
"${c[@]}" ps
printf '\nJob Hunter is running.\nn8n: http://%s\nllama.cpp: http://%s\n' "$endpoint_n8n" "$endpoint"
