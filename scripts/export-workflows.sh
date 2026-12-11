#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
tmp=$(mktemp)
remote="/tmp/job-hunter-export-$$.json"
compose=(docker compose -p "${COMPOSE_PROJECT_NAME:-job-hunter}")
trap 'rm -f "$tmp"; "${compose[@]}" exec -T n8n rm -f "$remote" >/dev/null 2>&1 || true' EXIT
"${compose[@]}" exec -T n8n n8n export:workflow --all --output="$remote"
"${compose[@]}" exec -T n8n cat "$remote" > "$tmp"
python3 - "$tmp" <<'PY'
import json, re, sys
from pathlib import Path
paths = {json.loads(p.read_text())['id']: p for p in Path('workflows').glob('*.json')}
raw = json.loads(Path(sys.argv[1]).read_text())
if len(raw) != 5 or {w['id'] for w in raw} != set(paths):
    raise SystemExit('Unexpected workflow IDs; export aborted')
secrets = []
profile = Path('profiles/candidate.json')
if profile.exists():
    identity = json.loads(profile.read_text())['professional_data'].get('identity', {})
    secrets.extend(v for k,v in identity.items() if k != 'location' and isinstance(v,str) and len(v)>=5)
env = Path('.env')
if env.exists():
    for line in env.read_text().splitlines():
        k, sep, v = line.partition('=')
        if sep and re.search(r'PASSWORD|TOKEN|SECRET|API_KEY|CANDIDATE_|CHAT_ID', k):
            v = v.strip().strip('"').strip("'")
            if len(v)>=5 and not k.endswith('LOCATION'): secrets.append(v)
outputs = {}
for w in raw:
    clean = {k:w[k] for k in ('id','name','description','nodes','connections','settings') if k in w}
    clean.update(active=False, staticData=None, pinData={}, tags=[])
    for n in clean['nodes']:
        n.pop('credentials',None)
        t=n['type']
        if t.endswith('.scheduleTrigger'): n['disabled']=True
        if t.endswith('.telegram'):
            n['parameters']['chatId']='={{ $env.TELEGRAM_CHAT_ID }}'
            n['disabled']=True
        if t.endswith('.emailSend'):
            n['parameters']['fromEmail']=''
            n['parameters']['toEmail']=''
            n['parameters']['html']=''
            n['disabled']=True
    content=json.dumps(clean,ensure_ascii=False,indent=2)+'\n'
    if any(v.casefold() in content.casefold() for v in secrets):
        raise SystemExit('Known private value found in '+paths[w['id']].name)
    if re.search(r'[0-9]{6,12}:[A-Za-z0-9_-]{30,}',content):
        raise SystemExit('Possible Telegram token found')
    outputs[paths[w['id']]]=content
for p,content in outputs.items(): p.write_text(content)
print('Five sanitized workflow definitions written; notifications disabled in release exports.')
PY
python3 tests/check.py
