"""Run a disposable CPU-only release install with synthetic data (requires Docker)."""
from concurrent.futures import ThreadPoolExecutor
from http.cookiejar import CookieJar
import json
import os
import re
from pathlib import Path
import secrets
import shutil
import stat
import subprocess
import tempfile
import time
from urllib.request import HTTPCookieProcessor, Request, build_opener

ROOT = Path(__file__).resolve().parents[1]
MAIN = "JobHunterPipeline01"


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def wait_for(check, label):
    for _ in range(60):
        result = check()
        if result:
            return result
        time.sleep(0.5)
    raise RuntimeError(f"Timed out waiting for {label}")


def prepare(workdir):
    for name in ("database", "scripts", "workflows"):
        shutil.copytree(ROOT / name, workdir / name)
    for name in ("deploy.sh", "compose.yaml"):
        shutil.copyfile(ROOT / name, workdir / name)
    (workdir / "profiles").mkdir()
    shutil.copyfile(ROOT / "profiles/candidate.example.json", workdir / "profiles/candidate.example.json")
    (workdir / "models").mkdir()
    (workdir / "models/synthetic.gguf").write_text("The fixture server does not load a model.")
    shutil.copytree(ROOT / "tests/fixtures", workdir / "fixtures")
    compose = workdir / "compose.yaml"
    text = compose.read_text()
    fixture_image = re.search(r"^    image: (n8nio/n8n:\S+)$", text, re.MULTILINE).group(1)
    text = text.replace('      N8N_BLOCK_ENV_ACCESS_IN_NODE:', '      N8N_SECURE_COOKIE: "false"\n      N8N_DIAGNOSTICS_ENABLED: "false"\n      N8N_BLOCK_ENV_ACCESS_IN_NODE:')
    text = re.sub(r"    image: \$\{LLAMA_IMAGE:[^}]+\}",
                  f'    image: {fixture_image}\n    entrypoint: ["node", "/fixture/server.cjs"]', text)
    text = text.replace("      - ./models:/models:ro", "      - ./fixtures:/fixture:ro")
    compose.write_text(text)
    collector = workdir / "workflows/01-collector.json"
    workflow = json.loads(collector.read_text())
    for node in workflow["nodes"]:
        params = node["parameters"]
        if node["name"] == "HTTP Request":
            params["url"] = "http://llama-cpp:8080/remotive"
        if node["name"] == "HTTP Request1":
            params["url"] = "http://llama-cpp:8080/cv"
        if node["name"] == "Edit Fields1":
            for field in params["assignments"]["assignments"]:
                if field["name"] == "url":
                    field["value"] = "http://llama-cpp:8080/listing"
    collector.write_text(json.dumps(workflow))
    details = workdir / "workflows/02-details-fetcher.json"
    workflow = json.loads(details.read_text())
    for node in workflow["nodes"]:
        if node["name"] == "Select CV.lv Jobs":
            node["parameters"]["query"] = node["parameters"]["query"].replace(
                r"^https://www\.cv\.lv/", "^http://llama-cpp:8080/"
            )
        if node["name"] == "If":
            value = node["parameters"]["conditions"]["conditions"][0]
            value["leftValue"] = '={{ $json.external_url === "http://llama-cpp:8080/details" }}'
    details.write_text(json.dumps(workflow))


def run_suite(workdir):
    prepare(workdir)
    env = dict(os.environ, COMPOSE_PROJECT_NAME="jh-test-" + secrets.token_hex(6),
               N8N_PORT="0", LLAMA_PORT="0", MODEL_FILE="synthetic.gguf")
    env.pop("POSTGRES_PASSWORD", None)
    compose = ["docker", "compose", "-p", env["COMPOSE_PROJECT_NAME"], "-f", "compose.yaml"]

    def run(*args, expected=0, data=None):
        completed = subprocess.run(args, cwd=workdir, env=env, input=data, text=True,
                                   capture_output=True, timeout=300)
        require(completed.returncode == expected,
                f"{args[0]} {args[1]} exited {completed.returncode}: {completed.stderr[-1800:]}")
        return completed

    def sql(statement):
        return run(*compose, "exec", "-T", "postgres", "psql", "-XAtq", "-v", "ON_ERROR_STOP=1",
                   "-U", "jobhunter", "-d", "jobhunter", data=statement).stdout.strip()

    def inspect_workflows():
        check = """
const d = new (require('node:sqlite').DatabaseSync)('/home/node/.n8n/database.sqlite',{readOnly:true});
const rows = d.prepare('select nodes, active, activeVersionId from workflow_entity').all();
const nodes = rows.flatMap(r => JSON.parse(r.nodes));
console.log(JSON.stringify({workflows: rows.length, inactive: rows.every(r => !r.active && !r.activeVersionId),
  schedule: nodes.some(n => n.type.endsWith('.scheduleTrigger') && n.disabled),
  bindings: nodes.filter(n => n.type.endsWith('.postgres') && n.credentials?.postgres?.id).length,
  credentials: d.prepare('select count(*) as count from credentials_entity').get().count}));
"""
        return json.loads(run(*compose, "exec", "-T", "n8n", "node", "-e", check).stdout)

    opener = build_opener(HTTPCookieProcessor(CookieJar()))

    def request(url, data=None):
        payload = json.dumps(data).encode() if data is not None else None
        with opener.open(Request(url, data=payload, headers={"Content-Type": "application/json"}), timeout=15) as result:
            return result.read()

    def execute():
        data = {"triggerToStartFrom": {"name": "Manual Trigger"}}
        return json.loads(request(f"{n8n}/rest/workflows/{MAIN}/run", data))["data"]["executionId"]

    def summary(run_id):
        row = sql(f"SELECT jsonb_build_array(status,summary) FROM pipeline_runs WHERE run_id='{int(run_id)}' AND finished_at IS NOT NULL;")
        return json.loads(row) if row else None

    try:
        run("bash", "deploy.sh")
        require(stat.S_IMODE((workdir / ".env").stat().st_mode) == 0o600, ".env permissions")
        n8n = "http://" + run(*compose, "port", "n8n", "5678").stdout.strip()
        model = "http://" + run(*compose, "port", "llama-cpp", "8080").stdout.strip()
        no_owner = run("bash", "deploy.sh", "--init-workflows", expected=1)
        require("Complete the n8n owner setup" in no_owner.stderr, "missing owner diagnostic")
        request(n8n + "/rest/owner/setup", {"email": "owner@example.invalid", "firstName": "Release",
                "lastName": "Fixture", "password": "Synthetic-" + secrets.token_hex(10)})
        run("bash", "deploy.sh", "--init-workflows")
        run("bash", "deploy.sh", "--init-workflows")
        expected = {"workflows": 5, "inactive": True, "schedule": True, "bindings": 16, "credentials": 1}
        require(inspect_workflows() == expected, "workflow bootstrap or repeated import")
        require(sql("SELECT has_schema_privilege('jobhunter_runtime','public','CREATE');") == "f",
                "workflow role can create schema objects")
        require(sql("SELECT count(*) FROM schema_migrations;") == "5", "migration ledger replay")
        require(sql("""SELECT public.model_profile('{"skills":[{"email":"canary@example.invalid","topic":"SQL"}]}'::jsonb)::text;""")
                == '{"skills": [{"topic": "SQL"}]}', "structured contact fields were not removed")
        main_export = json.loads((workdir / "workflows/00-orchestrator.json").read_text())
        gate = next(n["parameters"]["query"] for n in main_export["nodes"] if n["name"] == "Start Run")
        require(not sql("PREPARE gate(text,text) AS " + gate + "\nEXECUTE gate('early-schedule','scheduled');"),
                "schedule accepted before a successful manual draft")
        run("bash", "scripts/import-profile.sh", "--demo")
        duplicate = run("bash", "scripts/import-profile.sh", "--demo", expected=1)
        require("already exists" in duplicate.stderr, "demo must preserve profile 1")

        request(model + "/control?delay=1")
        with ThreadPoolExecutor(max_workers=2) as pool:
            run_ids = list(pool.map(lambda _: execute(), range(2)))
        require(len(set(run_ids)) == 2, "expected two distinct manual execution IDs")
        status, counts = wait_for(lambda: next((s for i in run_ids if (s := summary(i))), None), "first run")
        require(status == "completed" and counts["jobs_changed"] == counts["analyses_saved"] == counts["drafts_saved"] == 2,
                f"unexpected run status or summary: {status}, {counts}")
        require(sql("SELECT count(*) FROM pipeline_runs;") == "1", "overlapping trigger acquired the lock")
        require(sql("SELECT count(*) FROM jobs WHERE details_status='done' AND application_url IS NOT NULL;") == "1",
                "details and application URL")
        require(sql("SELECT count(*) FROM application_drafts WHERE raw_response IS NOT NULL;") == "2",
                "original draft responses retained")

        request(model + "/control")
        repeat_id = execute()
        status, counts = wait_for(lambda: summary(repeat_id), "repeat run")
        require(status == "completed" and all(count == 0 for count in counts.values()), "repeated work should be a no-op")

        request(model + "/control?invalid=1&changed=1")
        failed_id = execute()
        status, counts = wait_for(lambda: summary(failed_id), "partial run")
        require(status == "partial" and counts["errors"] == 1, "invalid LLM output must be linked to the run")
        require(sql(f"SELECT count(*) FROM pipeline_errors WHERE run_id='{int(failed_id)}' AND raw_response IS NOT NULL;") == "1",
                "invalid raw response missing")
        sql("UPDATE pipeline_work SET next_attempt=now() WHERE stage='analysis';")
        request(model + "/control?changed=1")
        recovered_id = execute()
        status, counts = wait_for(lambda: summary(recovered_id), "retry recovery")
        require(status == "completed" and counts["analyses_saved"] == counts["drafts_saved"] == 1, "changed vacancy should recover")
        sql("UPDATE candidate_profiles SET preferences = preferences || '{\"fixture_revision\":2}'::jsonb WHERE profile_id=1;")
        profile_id = execute()
        status, counts = wait_for(lambda: summary(profile_id), "profile revision")
        require(status == "completed" and counts["analyses_saved"] == counts["drafts_saved"] == 2, "profile revision not applied")

        sql("ALTER ROLE jobhunter_runtime PASSWORD 'synthetic-invalid-credential';")
        stale = run("bash", "deploy.sh", expected=1)
        require("saved n8n PostgreSQL credential could not connect" in stale.stderr, "stale credential went unnoticed")
        run("bash", "deploy.sh", "--repair-credential")
        run("bash", "deploy.sh")
        require(inspect_workflows() == expected, "credential repair modified workflow bindings or publication")
        rename = """
const d=new(require('node:sqlite').DatabaseSync)('/home/node/.n8n/database.sqlite');
d.prepare('update credentials_entity set name = ? where name = ?').run(process.argv[1], process.argv[2]);
"""
        run(*compose, "exec", "-T", "n8n", "node", "-e", rename, "Different owner credential", "Job Hunter PostgreSQL")
        credential_conflict = run("bash", "deploy.sh", "--repair-credential", expected=1)
        require("credential ID is already in use" in credential_conflict.stderr, "credential conflict not refused")
        run(*compose, "exec", "-T", "n8n", "node", "-e", rename, "Job Hunter PostgreSQL", "Different owner credential")
        source = workdir / "workflows/00-orchestrator.json"
        workflow = json.loads(source.read_text())
        workflow["nodes"][0]["position"][0] += 10
        source.write_text(json.dumps(workflow))
        collision = run("bash", "deploy.sh", "--init-workflows", expected=1)
        require("already exists with different state" in collision.stderr, "workflow collision not refused")
        require(inspect_workflows() == expected, "collision modified workflow state")
        print("Verified clean install, 16 bindings, concurrent trigger gate, replay, failure recovery, revisions, and credential repair.")
    finally:
        subprocess.run([*compose, "down", "--volumes", "--remove-orphans"], cwd=workdir, env=env,
                       capture_output=True, timeout=90, check=False)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="job-hunter-integration-") as workdir:
        run_suite(Path(workdir))
