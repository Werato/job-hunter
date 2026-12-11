# Job Hunter project map

Job Hunter ingests public vacancies, enriches CV.lv postings, evaluates them against candidate profile 1, and stores cover-letter drafts in PostgreSQL. n8n coordinates the pipeline and calls a local llama.cpp server. Use [AGENTS.md](../AGENTS.md) for repository working rules. Update both documents when architecture or operational contracts change.

## Deployment and configuration

| Path | Responsibility |
|---|---|
| [compose.yaml](../compose.yaml) | n8n with a persistent state volume, PostgreSQL 17 with a persistent data volume, and llama.cpp with a read-only model mount. n8n and llama.cpp publish loopback ports 5678 and 8090. PostgreSQL is reachable by service name within Compose. The optional `ollama` and `pdf` profiles start Ollama and Gotenberg. |
| [compose.gpu.yaml](../compose.gpu.yaml) | CUDA image and NVIDIA device reservation for llama.cpp. |
| [.env.example](../.env.example) | Environment template for the database password, GGUF filename, timezone, context size, and model threads. Compose also accepts image and GPU-layer overrides. Keep the populated `.env` local. |
| [deploy.sh](../deploy.sh) | Bash entry point using `COMPOSE_PROJECT_NAME` or the default `job-hunter`. Validates the configured GGUF, starts and checks PostgreSQL, initializes a fresh schema or recognizes an existing one, applies recorded migrations under an advisory lock, and checks llama.cpp and n8n HTTP readiness. `--gpu`, `--ollama`, and `--pdf` select optional configuration. `--init-workflows` invokes the owner-project bootstrap to import and bind all five exports. `--restore` restores local transfer artifacts and is mutually exclusive with workflow import. |
| [scripts/import-profile.sh](../scripts/import-profile.sh) | Imports a private JSON file, defaulting to `profiles/candidate.json`. Python checks profile ID 1, a nonblank name and object-shaped profile data and preferences. CSV streams into a temporary PostgreSQL table, then an upsert refreshes profile 1 and advances the identity sequence as needed. `--demo` imports the synthetic example without replacing profile 1. Run against the same Compose project as deployment. |
| [scripts/bootstrap-n8n.cjs](../scripts/bootstrap-n8n.cjs) | First-install helper for the pinned n8n SQLite deployment. Checks owner project and workflow IDs, imports and tests the PostgreSQL credential, binds staged exports, and keeps imported workflows inactive. Routine deployment checks current and published bindings on managed installations. `--repair-credential` targets the managed credential only. |
| [profiles/candidate.example.json](../profiles/candidate.example.json) | Fictional profile 1 for the insert-only demo import. |
| [backup-windows.ps1](../backup-windows.ps1) | Windows transfer helper. Stops source n8n, collects n8n volume state and a PostgreSQL dump, and packages local configuration, CV files, and models under `migration/`. Treat the transfer directory as private. |
| [test-llama.ps1](../test-llama.ps1), [test-ollama.ps1](../test-ollama.ps1) | Standalone PowerShell model smoke requests. Check endpoints against the current Compose configuration before use. |
| [SETUP.md](../SETUP.md), [.gitignore](../.gitignore) | First-install, manual test, and troubleshooting instructions, plus ignore rules for local runtime artifacts. |

Configure an n8n owner in the browser, then run `deploy.sh --init-workflows` to create the credential and bind the PostgreSQL nodes during import. The exports are inactive. The imported Schedule Trigger is disabled until the operator explicitly enables it after a successful manual test. Model files, candidate profiles, and CVs are local inputs. Compose mounts `cv/` at `/files/cv` as read-only and private `applications/` at `/files/applications` as read-write for generated documents. Both are excluded from Git.

## Workflow contracts

The orchestrator calls the four child workflows in this order and waits for each call. Every child has a manual trigger and a `Called by Pipeline` sub-workflow trigger. Child selection queries read the database directly. Upstream items trigger the next stage rather than defining its work queue.

| Workflow | Inputs and important nodes | Outputs and dependencies |
|---|---|---|
| [00-orchestrator.json](../workflows/00-orchestrator.json) | Manual trigger or scheduled cron `0 */3 * * *` in the configured timezone. `Start Run` expires stale rows and attempts to register the n8n execution ID. `Collect Jobs`, `Fetch Details`, `Analyze Jobs`, and `Generate Drafts` call child workflows by ID. | `Log …` nodes record child call failures. `Finish Run` and `Finish Failed Run` update run status and a summary based on run-linked write events and errors. A trigger that loses the run slot invokes no child stages. The start query attempts overlap protection, and an explicit acquisition branch is still needed. |
| [01-collector.json](../workflows/01-collector.json) | Requests the Remotive remote-jobs API with an MLOps search and the CV.lv vacancy-search API. `Split Out` and `Split Out1` unpack `jobs` and `vacancies`. `Edit Fields` and `Edit Fields1` map source-specific IDs, titles, companies, descriptions, dates, locations, and URLs to the job row shape. | `Merge` combines sources. `Filter` applies a role-title regex. `Remove Duplicates` compares `source, job_id`. `Insert rows in a table` inserts into `jobs` and refreshes existing keys only when normalized source fields change. |
| [02-details-fetcher.json](../workflows/02-details-fetcher.json) | `Select CV.lv Jobs` reads up to 20 newest pending CV.lv rows. `Fetch CV.lv Page` loads each listing. `Parse CV.lv Page` extracts the `src` of the details iframe. `If` checks for a nonempty URL, then `Fetch External Page` loads it and `Parse External Page` extracts body text. | `Normalize Description` trims text and restores job identity using the linked input item. `Execute a SQL query` updates the description, timestamp, and status `done` and stores the validated external vacancy URL in `application_url`. Transient failures use a bounded retry delay. A missing usable URL or exhausted retry budget becomes `unavailable`. |
| [03-job-analyzer.json](../workflows/03-job-analyzer.json) | `Select Job and Profile` reads up to 10 newest jobs with descriptions and no current analysis for profile 1. Pending CV.lv rows are excluded. The HTTP node submits candidate data, preferences, title, and description to `http://llama-cpp:8080/v1/chat/completions` with a requested JSON schema. | `Code in JavaScript` checks the finish reason, parses JSON, checks score, boolean, string, and array types, and captures token/model diagnostics. `If` sends valid items to `Save Job Analysis`, a composite-key upsert. `Log Invalid Analysis` writes the original rejected text to `pipeline_errors` and links the parent run when available. |
| [04-application-generator.json](../workflows/04-application-generator.json) | `Select Matching Jobs` joins jobs, candidate profiles, and analysis. Selects up to five recommendations without a current draft for profile 1, with a score of 70–100 and an eligible role category. `Select CV` maps category to a local .NET or MLOps CV path. `Generate Cover Letter` sends the profile, vacancy, and analysis to the same llama.cpp chat endpoint. | `Save Application Draft` inserts response text and the selected CV path, refreshing the draft for a new eligible revision and retaining original model text. The path is stored as a reference. |

## Database ownership and access

[database/init.sql](../database/init.sql) defines the fresh schema. [deploy.sh](../deploy.sh) applies each numbered migration in its own transaction on deployment. The advisory lock and `schema_migrations` ledger make each application atomic and prevent routine replay.

| Table | Identity and data | Readers and writers |
|---|---|---|
| `candidate_profiles` | Identity `profile_id`; JSONB `professional_data` and `preferences`. | Profile importer upserts. Analyzer and application generator read profile 1. |
| `jobs` | Composite key `(source, job_id)`; vacancy fields, detail status, and timestamps. | Collector inserts. Detail fetcher reads and updates. Analyzer and application generator read. Run-linked writes are counted from pipeline events. |
| `job_analysis` | One row per job/profile pair, with FKs to the job and candidate. JSONB `result` and `diagnostics`, plus text `raw_response`. | Analyzer checks eligibility and upserts. Application generator reads. Run-linked writes are counted from pipeline events. |
| `application_drafts` | One row per job/profile pair, with an FK to the corresponding analysis. Stores cover-letter text and a CV path. | Application generator checks for existing drafts and inserts. Run-linked writes are counted from pipeline events. |
| `pipeline_runs` | `run_id` primary key, status, timestamps, JSONB summary, and a partial unique index for status `running`. | Orchestrator creates and finalizes rows. |
| `pipeline_errors` | Identity error ID, nullable run FK, stage, message, optional raw response, and timestamp. | Orchestrator writes linked stage errors and counts them at finalization. Child workflows write item errors and link them to the run when invoked by the orchestrator. |

| Migration | Purpose |
|---|---|
| [database/migrations/001_pipeline.sql](../database/migrations/001_pipeline.sql) | Creates pipeline runs, pipeline errors, drafts, and the partial unique run index where absent. |
| [database/migrations/002_relational_integrity.sql](../database/migrations/002_relational_integrity.sql) | Adds foreign keys and indexes to the legacy schema and records the preferred clustering index for jobs. |
| [database/migrations/003_schema_alignment.sql](../database/migrations/003_schema_alignment.sql) | Adds `jobs.application_url`. Existing deployments keep any legacy `cv_versions` table and records. |
| [database/migrations/004_analysis_response.sql](../database/migrations/004_analysis_response.sql) | Adds raw response columns to analyses and pipeline errors. |

| [database/migrations/005_work_integrity.sql](../database/migrations/005_work_integrity.sql) | Adds JSONB and status checks, input revisions, original draft responses, run events, work claims, and the current job/profile view. |

[database/runtime-role.sql](../database/runtime-role.sql) provisions restricted privileges for the dedicated workflow account. `pipeline_work` holds one claim per stage, job, and profile, with a 40-minute lease and up to five attempts per revision. `pipeline_events` records successful writes by run and stage. Standalone stages acquire item claims without a parent run link. `job_profile_inputs` calculates revisions from normalized input content. Identical replay leaves results stable. Updated inputs can replace a result after a successful pass. An earlier draft remains in the database until an eligible replacement is produced and can be identified as stale by its revision. Prompt-policy changes should bump the corresponding revision label in workflow queries.

## Implementation boundaries

- **Implemented:** collection, CV.lv detail retrieval, local LLM scoring, draft persistence, manual triggers, a configurable scheduled orchestrator, and basic run bookkeeping.
- **Available infrastructure:** Ollama and Gotenberg can be started as optional services. The workflow exports use llama.cpp and persist draft text with a CV path. PDF rendering, email delivery, and application submission have no workflow implementation.
- **Vacancy URLs:** `jobs.url` is the listing source. `jobs.application_url` is the successfully fetched external vacancy page when available. It may be a job description page rather than an application form.
- **Automated checks:** [tests/check.py](../tests/check.py) validates export contracts. [tests/integration.py](../tests/integration.py) runs the full deployment against local fixtures. [.github/workflows/checks.yml](../.github/workflows/checks.yml) runs both without a GPU.
- **Verification boundary:** The release smoke test uses disposable PostgreSQL and n8n instances, synthetic vacancy and model responses, and the same manual execution path as the n8n editor. The pinned CPU image was also tested with the default GGUF and the analyzer schema. Live job-board responses, NVIDIA execution, and Windows transfers need separate verification.

Azure: azure/run.yml supports prepare, run and list_workflows. scripts/prepare-environment.sh starts local GPU services and checks readiness; run prepares before executing. No workflow import or schedule activation. PostgreSQL password is explicitly passed to n8n for environment expressions; access is not a per-variable allowlist.

Candidate identity for document generation is supplied through local .env CANDIDATE_NAME, CANDIDATE_EMAIL, CANDIDATE_PHONE, CANDIDATE_LOCATION and CANDIDATE_GITHUB variables passed to n8n. Keep actual values private; model_profile filtering remains unchanged.

Application folders contain CV.pdf, CoverLetter.pdf and Vacancy.txt (original listing URL). Azure scheduling is configured at 20:00 UTC; keep only one scheduled pipeline. Release exports disable notification nodes and remove credential references.

## Current maintenance priorities (2026-12-11)

The prioritized technical debt and regression-test backlog are in [AGENTS.md](../AGENTS.md). Older workflow descriptions above require reconciliation with current exports: the details selector is read-only and unbounded, iframe extraction has a listing-URL fallback, and application generation produces local PDFs. The scheduled run exposed inconsistent finalization/error reporting; the exact cause remains unverified. Azure remains the intended sole scheduler. Existing static and isolated integration tests need regression coverage before further feature development.
