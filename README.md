# Job Hunter

Job Hunter collects job listings, enriches CV.lv vacancies, ranks them against a local candidate profile with llama.cpp, and generates tailored CV and cover-letter PDFs for review. PostgreSQL holds the pipeline data and n8n orchestrates the work. The workflow ends at draft generation and leaves submission to the user.

## Quick start

Install Docker Engine with Compose v2, Bash, Python 3, OpenSSL, and curl. Download and verify the default GGUF using the commands in [SETUP.md](SETUP.md#prerequisites). For NVIDIA deployment, install the NVIDIA Container Toolkit and use `--gpu` in both deployment commands.

```bash
bash deploy.sh
# Complete owner setup at http://localhost:5678
bash deploy.sh --init-workflows
bash scripts/import-profile.sh --demo
```

Open **Job Hunter - Pipeline** in n8n and click **Execute workflow**. Inspect the result and confirm an eligible listing produced a draft before publishing the child workflows and enabling the orchestrator's schedule. Live vacancy availability and model output affect the number of drafts. The release integration suite uses predictable synthetic inputs.

## Architecture

```mermaid
flowchart LR
    Trigger[Manual n8n or Azure DevOps trigger] --> Run[Orchestrator]
    Run --> Collect[Collect listings]
    Collect --> Details[Fetch CV.lv details]
    Details --> Analyze[Analyze match]
    Analyze --> Draft[Generate draft]
    Sources[Remotive and CV.lv] --> Collect
    Pages[Public vacancy pages] --> Details
    Analyze <--> Model[Local llama.cpp]
    Draft <--> Model
    Draft --> PDF[CVEdit / Gotenberg]
    PDF --> Files[Local application files]
    Collect --> PG[(PostgreSQL)]
    Details --> PG
    Analyze <--> PG
    Draft <--> PG
    Run --> PG
    Profile[Synthetic or local profile] --> PG
```

| Workflow | Role |
|---|---|
| Orchestrator | Acquires a run slot, invokes the four stages, and records a run summary. |
| Collector | Normalizes job listings from Remotive and CV.lv by source and job ID. |
| Details fetcher | Extracts description text and records the validated external vacancy URL when available. |
| Analyzer | Scores current vacancy and profile inputs with a local model and validates the structured result. |
| Application generator | Persists a cover letter and a local CV path for an eligible current analysis. |

See the [project map](docs/PROJECT_MAP.md) for workflow files, dependencies, tables, and data revision rules.

## Azure DevOps — hybrid automation

Azure DevOps acts as the control plane; a self-hosted Linux agent executes the pipeline on the local workstation. Docker Compose runs n8n, PostgreSQL, llama.cpp and the PDF generation services locally.

```mermaid
flowchart LR
    Azure[Azure DevOps: manual or scheduled run] --> Agent[Self-hosted Linux agent]
    subgraph Local[Local infrastructure]
        Agent --> Compose[Docker Compose]
        Compose --> N8N[n8n]
        N8N --> DB[(PostgreSQL)]
        N8N --> LLM[Local LLM inference]
        N8N --> PDF[CVEdit / Gotenberg]
        PDF --> Files[Private application folders]
    end
    Agent --> Status[Technical run summary]
    Status --> Azure
```

- [Pipeline definition](azure/run.yml): manual actions and daily scheduling at 20:00 UTC.
- [Environment preparation](scripts/prepare-environment.sh): starts and checks local services.
- [Local control script](scripts/azure-control.py): executes the local workflow and reports technical status without uploading raw model output or application documents.
- [Workflow export](scripts/export-workflows.sh): removes pinned data and credential references, checks known private values, and validates release definitions.

Manual Azure execution has been verified; the first scheduled execution has not yet been confirmed. Configure only one scheduled pipeline and keep the Azure project private. Local workflow edits are not automatically imported from Git by Azure.

## Application output

Each eligible vacancy gets a private folder under `applications/` containing `CV.pdf`, `CoverLetter.pdf` and `Vacancy.txt` (the original vacancy URL). Existing drafts are excluded from subsequent selection. Review every generated document before submitting it; no application is sent automatically.

## Data handling

Keep `.env`, real profiles, CVs, models, and transfer artifacts outside Git. n8n and the inference endpoint bind to loopback by default. Candidate inputs go to the local model with common structured contact keys removed. Free-text fields can still contain personal information. PostgreSQL retains the latest original analysis and draft text alongside validated data and stores rejected model text with diagnostic errors. Treat those database records and any transfer archives as private. Use the supplied fictional profile for demonstrations.

## Checks

```bash
python3 tests/check.py
python3 tests/integration.py
```

The integration suite starts an isolated Docker project with synthetic source and model responses. It uses no GPU or live vacancy API. CI runs both checks.

## License

The original project code and documentation are licensed under the [MIT License](LICENSE). Dependencies, model weights, and source data retain their own terms.
