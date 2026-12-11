#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")/.."
umask 077
export COMPOSE_PROJECT_NAME=job-hunter
# Refuse to recreate services during an active n8n execution.
c=(docker compose -p job-hunter -f compose.yaml -f compose.gpu.yaml)
if [[ -n $("${c[@]}" ps -q --status running n8n) ]]; then
  active=$("${c[@]}" exec -T n8n node --disable-warning=ExperimentalWarning -e "const {DatabaseSync}=require('node:sqlite');const d=new DatabaseSync('/home/node/.n8n/database.sqlite',{readOnly:true});console.log(d.prepare(\"select count(*) as n from execution_entity where status in ('running','new','waiting')\").get().n)")
  [[ "$active" == 0 ]] || { echo "Active n8n execution; preparation refused."; exit 1; }
fi
export LLAMA_GPU_LAYERS=${LLAMA_GPU_LAYERS:-99}
mkdir -p -m 700 applications
"${c[@]}" up -d --wait --wait-timeout 180 postgres gotenberg cvedit n8n llama-cpp
"${c[@]}" exec -T n8n node -e 'if(!process.env.POSTGRES_PASSWORD || process.env.N8N_BLOCK_ENV_ACCESS_IN_NODE!=="false")process.exit(1); (async()=>{for(const url of ["http://cvedit:8080/health","http://llama-cpp:8080/health"]){let ok=false;for(let i=0;i<120;i++){try{ok=(await fetch(url,{signal:AbortSignal.timeout(3000)})).ok}catch{}if(ok)break;await new Promise(r=>setTimeout(r,3000))}if(!ok)throw Error("Service not ready: "+url)}})().catch(e=>{console.error(e.message);process.exit(1)})'
"${c[@]}" exec -T postgres sh -ec 'PGPASSWORD="$POSTGRES_PASSWORD" psql -h 127.0.0.1 -U jobhunter -d jobhunter -Atqc "select 1"' >/dev/null
echo "Local environment ready."
