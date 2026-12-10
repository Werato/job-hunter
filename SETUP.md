# Install Job Hunter

## Prerequisites

Use a Linux host or Linux shell with Bash, Docker Engine, Docker Compose v2 with support for `up --wait` and `config --format json`, Python 3, OpenSSL, and curl. Allow Docker access for your account. The n8n and model endpoints bind to loopback ports 5678 and 8090. The optional GPU configuration requires a compatible NVIDIA driver and NVIDIA Container Toolkit. Use the CPU instructions if you do not have a supported NVIDIA setup.

Download the default Qwen2.5 Coder 7B Instruct Q4_K_M GGUF (4.68 GB). Allow disk space for the model and Docker images, plus memory for the model and the configured context. The GGUF checksum is published on the model file page. [Qwen model file](https://huggingface.co/Qwen/Qwen2.5-Coder-7B-Instruct-GGUF/blob/13fb94bfda8c8cf22497dc57b78f391a9acb426a/qwen2.5-coder-7b-instruct-q4_k_m.gguf)

```bash
mkdir -p models
model=qwen2.5-coder-7b-instruct-q4_k_m.gguf
curl --fail --location --output "models/$model" \
  "https://huggingface.co/Qwen/Qwen2.5-Coder-7B-Instruct-GGUF/resolve/13fb94bfda8c8cf22497dc57b78f391a9acb426a/$model"
printf '%s  %s\n' \
  509287f78cb4d4cf6b3843734733b914b2c158e43e22a7f4bf5e963800894d3c "models/$model" |
  sha256sum --check
```

For another compatible GGUF, set `MODEL_FILE` in your local `.env` and place that file under `models/`. Use [.env.example](.env.example) as the template if needed. Leave its password value empty on a clean installation to let deployment generate it.

## First install

1. From the repository root, run `bash deploy.sh` (CPU) or `bash deploy.sh --gpu` (NVIDIA). Deployment generates the PostgreSQL password in a mode-600 `.env`, initializes PostgreSQL, and starts n8n and llama.cpp.
2. Open `http://localhost:5678` and complete n8n owner setup in your browser.
3. Run `bash deploy.sh --init-workflows`, adding `--gpu` if used in step 1. This imports one PostgreSQL credential into the owner's project and binds it to the PostgreSQL nodes across all five workflows. The orchestrator's Schedule Trigger is disabled.
4. Run `bash scripts/import-profile.sh --demo`. It inserts the fictional profile only if profile 1 is free. To intentionally update profile 1 with your own local file, run `bash scripts/import-profile.sh /path/to/private-profile.json`. The current workflows store a CV path reference. A CV file is optional for generating draft text.
5. In n8n, open **Job Hunter - Pipeline** and use **Execute workflow**. Inspect the live editor output and the run summary in PostgreSQL. Routine execution payloads are not retained by default. Confirm the run completed and review linked rows in `pipeline_errors` if it is partial or failed. Live vacancies and model scores vary. A run with zero eligible jobs has not verified draft generation, so test with an eligible vacancy before enabling the schedule.
6. After a successful manual pipeline test, publish the four child workflows so the scheduled run can call their published versions. When ready to start scheduled runs, enable **Schedule Trigger** in the orchestrator and publish it. The installer leaves all five workflows unpublished. The scheduled path also checks for a completed manual run that produced a draft.

## Existing installations and troubleshooting

- For routine deployment use the same flags as before, omitting `--init-workflows`. Keep your original `.env`, PostgreSQL volume, n8n volume, profiles, CVs, and models. Applicable SQL migrations still run. The bootstrap refuses workflow ID conflicts and preserves existing definitions. `--restore` is a separate Windows transfer path and cannot be combined with `--init-workflows`.
- **Missing model or model readiness failure.** Verify the indicated filename and checksum. Inspect `docker compose -p job-hunter logs llama-cpp` locally for memory, image, or GPU errors.
- **Owner setup incomplete.** Complete the owner screen, then rerun the same bootstrap command. Imported workflow and credential IDs are stored in the n8n volume. Matching inactive imports are reused after an interruption.
- **Workflow or credential conflict.** Inspect the owner project in n8n. The bootstrap stops on conflicting IDs or changed workflows. Existing projects can keep their current bindings. To adopt a newer workflow bundle, review the export changes and deliberately update your workflows in n8n. Routine deployment preserves their publication state.
- **Saved n8n credential fails.** Run `bash deploy.sh --repair-credential` with the same project and GPU flags. It repairs and tests only the bootstrap-managed credential, moving an older managed binding to the restricted runtime role. Repair manually created credentials in n8n.
- **A second installation on the same host.** Set a different `COMPOSE_PROJECT_NAME`, `N8N_PORT`, and `LLAMA_PORT` in the shell for both deployment and profile import. Use a distinct `OLLAMA_PORT` if enabling Ollama.
- **PostgreSQL authentication failure.** Check that local `.env` contains the original password used by the existing database volume. Compose environment overrides can affect the password supplied to the container.
- **Migration failed.** Check the SQL filename and PostgreSQL error. If existing rows violate a foreign key, reconcile those business records before retrying. Legacy CV records stay in the original table.
- **Transfer interrupted.** Retry `bash deploy.sh --restore` against the same target project and transfer files. The PostgreSQL checkpoint prevents reloading a completed database. Use trusted local transfer archives containing regular files and directories. Existing custom database grants should be reviewed separately after a cross-host restore.
- **Service startup failed.** Check the service named by deployment using `docker compose -p job-hunter logs SERVICE`. Service logs and n8n execution data may contain private information. Keep them local.

Ollama is optional. CVEdit and Gotenberg are installed by default. Docker builds CVEdit from the pinned public GitHub commit in compose.yaml. The application generator returns a cover-letter PDF in binary.data on a separate branch; it is not persisted or sent automatically. Set professional_data.name in your private profile to personalize the PDF header. Existing customized workflows are not overwritten by deploy.sh. The five included workflows use llama.cpp and produce draft records in PostgreSQL.

## Inspecting a manual run

```bash
docker compose -p "${COMPOSE_PROJECT_NAME:-job-hunter}" exec postgres   psql -U jobhunter -d jobhunter -c 'SELECT run_id,status,summary FROM pipeline_runs ORDER BY started_at DESC LIMIT 5;'
```

Review linked error metadata locally using the same account. Raw model responses may contain candidate information. Current results retain original model text and rejected output is stored alongside its error. Apply your local data-retention policy to these records. The workflow runtime role cannot alter the schema.
