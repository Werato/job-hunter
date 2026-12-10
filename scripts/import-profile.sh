#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
demo=0
if [[ "${1:-}" == --demo ]]; then
    demo=1
    shift
    input=profiles/candidate.example.json
else
    input="${1:-profiles/candidate.json}"
    if (( $# )); then shift; fi
fi
if (( $# )); then
    echo 'Usage: bash scripts/import-profile.sh [--demo | private-profile.json]' >&2
    exit 1
fi
if [[ ! -s "$input" ]]; then
    echo "ERROR: Profile not found or empty: $input" >&2
    exit 1
fi
command -v python3 >/dev/null || { echo 'ERROR: python3 required' >&2; exit 1; }
tmp=$(mktemp)
trap 'rm -f -- "$tmp"' EXIT
python3 - "$input" "$tmp" <<'PY'
import csv, json, sys
with open(sys.argv[1], encoding='utf-8-sig') as f:
    try:
        p = json.load(f)
    except (ValueError, UnicodeError):
        raise SystemExit('ERROR: Profile must contain valid UTF-8 JSON') from None
if not isinstance(p, dict) or type(p.get('profile_id')) is not int or p['profile_id'] != 1:
    raise SystemExit('ERROR: expected profile_id 1 for the current workflows')
if not isinstance(p.get('profile_name'), str) or not p['profile_name'].strip():
    raise SystemExit('ERROR: profile_name must be a non-empty string')
for key in ('professional_data', 'preferences'):
    if not isinstance(p.get(key), dict):
        raise SystemExit(f'ERROR: {key} must be a JSON object')
if not p['professional_data']:
    raise SystemExit('ERROR: professional_data must not be empty')
with open(sys.argv[2], 'w', encoding='utf-8', newline='') as f:
    csv.writer(f).writerow([p['profile_id'], p['profile_name'], json.dumps(p['professional_data'], ensure_ascii=False), json.dumps(p['preferences'], ensure_ascii=False)])
PY
conflict='DO UPDATE SET profile_name = EXCLUDED.profile_name, professional_data = EXCLUDED.professional_data, preferences = EXCLUDED.preferences, updated_at = now() WHERE (candidate_profiles.profile_name,candidate_profiles.professional_data,candidate_profiles.preferences) IS DISTINCT FROM (EXCLUDED.profile_name,EXCLUDED.professional_data,EXCLUDED.preferences)'
if (( demo )); then conflict='DO NOTHING'; fi

compose=(docker compose -p "${COMPOSE_PROJECT_NAME:-job-hunter}" -f compose.yaml)
container=$("${compose[@]}" ps -q postgres)
if [[ -z "$container" ]] ||
   [[ $(docker inspect --format '{{ index .Config.Labels "com.docker.compose.project.working_dir" }}' "$container") != "$PWD" ]]; then
    echo 'ERROR: No running PostgreSQL container belongs to this checkout and project.' >&2
    exit 1
fi

result=$("${compose[@]}" exec -T postgres psql -X -Atq -v ON_ERROR_STOP=1 -U jobhunter -d jobhunter \
  -c 'BEGIN' \
  -c 'CREATE TEMP TABLE profile_import (profile_id integer, profile_name text, professional_data jsonb, preferences jsonb)' \
  -c '\copy profile_import FROM STDIN WITH (FORMAT csv)' \
  -c "WITH imported AS (
        INSERT INTO public.candidate_profiles (profile_id, profile_name, professional_data, preferences)
        OVERRIDING SYSTEM VALUE SELECT profile_id, profile_name, professional_data, preferences FROM profile_import
        ON CONFLICT (profile_id) $conflict RETURNING profile_id
      )
      SELECT setval(
        pg_get_serial_sequence('public.candidate_profiles', 'profile_id'),
        GREATEST(imported.profile_id, (SELECT max(profile_id) FROM public.candidate_profiles),
                 (SELECT last_value FROM public.candidate_profiles_profile_id_seq)),
        true
      ) FROM imported" \
  -c 'COMMIT' < "$tmp") || {
    echo 'ERROR: Profile import failed. Start Job Hunter and check PostgreSQL connectivity and schema.' >&2
    exit 1
}
if [[ -z "$result" ]] && (( demo )); then
    echo 'ERROR: Profile 1 already exists. The demo import left it intact.' >&2
    exit 1
fi
echo 'Profile 1 imported successfully.'
