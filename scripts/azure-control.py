"""Local n8n control; only technical metadata may reach Azure logs."""
import json
import os
import re
import subprocess
import sys
import tempfile

WORKFLOW = "JobHunterPipeline01"


def command(args):
    return subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)


def query(sql):
    result = command(["docker", "compose", "-p", "job-hunter", "exec", "-T", "postgres", "psql", "-X", "-U", "jobhunter", "-d", "jobhunter", "-At", "-v", "ON_ERROR_STOP=1", "-c", sql])
    if result.returncode:
        raise RuntimeError("Database query failed; inspect locally.")
    return result.stdout.strip()


def metadata():
    js = """const {DatabaseSync}=require('node:sqlite');
const d=new DatabaseSync('/home/node/.n8n/database.sqlite',{readOnly:true});
console.log(JSON.stringify(d.prepare('select id,active,versionId,updatedAt from workflow_entity').all()));"""
    result = command(["docker", "compose", "-p", "job-hunter", "exec", "-T", "n8n", "node", "--disable-warning=ExperimentalWarning", "-e", js])
    if result.returncode:
        raise RuntimeError("Cannot read local workflow metadata.")
    allowed = {WORKFLOW, "xUeK5bds33Fghu5W", "uxKvzrurrnwMHykx", "UNq1RRRECNMUBZH5", "SrFVxX2Sa0VFucB0"}
    rows = [r for r in json.loads(result.stdout) if r["id"] in allowed]
    for r in rows:
        print(json.dumps(r), flush=True)
    if not any(r["id"] == WORKFLOW for r in rows):
        raise RuntimeError("Orchestrator missing.")


def main():
    os.chdir(os.environ.get("JOB_HUNTER_PATH", "/opt/job-hunter"))
    metadata()
    if sys.argv[1] == "list_workflows":
        return 0
    if sys.argv[1] != "run":
        raise RuntimeError("Unsupported action.")
    if query("SELECT count(*) FROM pipeline_runs WHERE status='running' AND started_at >= now()-interval '3 hours'") != "0":
        raise RuntimeError("A Job Hunter run is already active.")
    before = query("SELECT coalesce(max(run_id::bigint),0) FROM pipeline_runs")
    if not re.fullmatch(r"[0-9]+", before):
        raise RuntimeError("Invalid run watermark.")
    print("Executing local manual workflow; raw output suppressed.", flush=True)
    with tempfile.NamedTemporaryFile(prefix="jobhunter-cli-", suffix=".log", delete=False) as log:
        result = subprocess.run(["docker", "compose", "-p", "job-hunter", "exec", "-T", "-e", "N8N_RUNNERS_BROKER_PORT=5680", "n8n", "n8n", "execute", "--id=" + WORKFLOW], stdout=log, stderr=subprocess.STDOUT)
    print(f"n8n CLI exit code: {result.returncode}; raw diagnostics retained locally.", flush=True)
    rows = query("SELECT json_build_object('run_id',run_id,'status',status,'errors',summary->>'errors','jobs_changed',summary->>'jobs_changed','details_updated',summary->>'details_updated','analyses_saved',summary->>'analyses_saved','drafts_saved',summary->>'drafts_saved') FROM pipeline_runs WHERE run_id::bigint > " + before + " ORDER BY run_id::bigint")
    records = [json.loads(line) for line in rows.splitlines() if line]
    if len(records) != 1:
        raise RuntimeError("No unique new pipeline run found; inspect local CLI diagnostics.")
    record = records[0]
    print(json.dumps(record), flush=True)
    if result.returncode or record["status"] not in ("completed", "partial"):
        raise RuntimeError("Local workflow failed or did not finish.")
    if record["status"] == "partial":
        print("##vso[task.complete result=SucceededWithIssues;]Local workflow completed with errors.")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except RuntimeError as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(1)
    except Exception:
        print("Job Hunter control failed; inspect local n8n and database diagnostics.", file=sys.stderr)
        sys.exit(1)
