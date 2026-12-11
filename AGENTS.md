# Job Hunter

Job Hunter collects vacancies, matches them against a local candidate profile, and generates cover-letter drafts for review. The stack is n8n, PostgreSQL 17, and llama.cpp under Docker Compose. Bash handles deployment and profile import. PowerShell supports Windows transfer and model smoke checks.

- Use [docs/PROJECT_MAP.md](docs/PROJECT_MAP.md) to locate the relevant workflows, tables, scripts, and configuration. Read only the files needed for the current task. Avoid repeated repository-wide scans.
- Keep vacancy identity as `(source, job_id)` and preserve the job, profile, analysis, and draft relationships. JSONB is intentional for candidate profiles, LLM results, and diagnostics. Validate the fields workflows depend on.
- When changing a workflow, check its caller, input and output contracts, item links, and matching SQL. Preserve workflow IDs and update expressions and connections when renaming nodes. Use parameterized SQL for values.
- Keep [database/init.sql](database/init.sql) and the numbered migrations aligned. Fresh deployments apply the baseline and then pending migrations. Use a new migration for a schema change, preserve existing data, and verify fresh install, supported upgrade, and retry behavior.
- Use [SETUP.md](SETUP.md) for owner setup, first-install workflow bootstrap, and the synthetic profile. Keep the schedule disabled until a successful manual pipeline run.
- Start with targeted syntax and static checks. Use synthetic profiles and source/model responses for runtime tests. Test the affected workflow through its normal entry point and report checks you could not run.
- Keep credentials, private candidate/CV data, execution payloads, and transfer archives out of commits, examples, logs, and responses. Do not create unnecessary backups.
- Separate confirmed behavior from assumptions and unverified runtime behavior. Preserve existing user changes and do not commit without explicit approval.
- Update this file and [docs/PROJECT_MAP.md](docs/PROJECT_MAP.md) together when architecture or operational contracts change.
- Run `python3 tests/check.py` for static workflow contracts and `python3 tests/integration.py` for an isolated CPU-only release check. Use the same Compose project selection for deployment and profile imports.

- Keep generated application documents in local `applications/`, mounted at `/files/applications` with write access. Keep `cv/` read-only and both directories outside Git.

Azure prepare/run fast-forwards the local checkout only when clean; prepare starts GPU Compose services and checks readiness without importing workflows. n8n receives POSTGRES_PASSWORD explicitly; environment expressions are enabled and trusted editors can read container environment.

Candidate identity for document generation is supplied through local .env CANDIDATE_NAME, CANDIDATE_EMAIL, CANDIDATE_PHONE, CANDIDATE_LOCATION and CANDIDATE_GITHUB variables passed to n8n. Keep actual values private; model_profile filtering remains unchanged.

Application folders contain CV.pdf, CoverLetter.pdf and Vacancy.txt (original listing URL). Azure scheduling is configured at 20:00 UTC; keep only one scheduled pipeline. Release exports disable notification nodes and remove credential references.
