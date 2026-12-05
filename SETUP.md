# Job Hunter: clean deployment

Copy the archive contents into the existing repository. Replace the old deploy.sh and replace any raw workflow exports with the four sanitized files. Do not commit raw exports, .env, CVs, models or the candidate profile.

On Ubuntu, place Qwen3-4B-Instruct-2507-Q4_K_M.gguf in models/ and run `bash deploy.sh --gpu --init-workflows` for a first install only (omit --gpu for CPU). Confirm IMPORT. The script creates the schema if the public schema has no tables. It does not update an existing schema. If import fails because the n8n owner has not been configured, finish owner setup at http://localhost:5678 and repeat the import on an empty n8n instance. Regular restarts: `bash deploy.sh --gpu` (no import). Do not combine --restore and --init-workflows.

Configure the n8n owner and create a PostgreSQL credential: host postgres, port 5432, database jobhunter, user jobhunter, password from .env, SSL disabled on the local Docker network. Assign it to all six PostgreSQL nodes. Create SMTP credentials and assign them to Send an Email. The email node is disabled and addresses are placeholders: replace both addresses and enable only after testing.

The schema-only dump contains no candidate profile. Transfer that row privately from the old database (profile_id=1), or create it manually, and copy CV_DotNet.pdf and CV_MLOps.pdf to cv/. The model is not in Git.

All workflows have manual triggers and are inactive; no workflow is executed during deployment. The CV.lv Cookie header and pinned responses were removed; live requests need testing. Workflow IDs and node connections are preserved. No Docker integration test has been performed.
