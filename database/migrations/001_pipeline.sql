CREATE TABLE IF NOT EXISTS public.pipeline_runs (
 run_id text PRIMARY KEY, started_at timestamptz NOT NULL DEFAULT now(), finished_at timestamptz, status text NOT NULL DEFAULT 'running', summary jsonb NOT NULL DEFAULT '{}'::jsonb
);
CREATE TABLE IF NOT EXISTS public.pipeline_errors (
 error_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, run_id text, stage text NOT NULL, message text NOT NULL, created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS public.application_drafts (
 source text NOT NULL, job_id text NOT NULL, profile_id integer NOT NULL, cover_letter text NOT NULL, cv_path text, created_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY(source,job_id,profile_id)
);
CREATE UNIQUE INDEX IF NOT EXISTS pipeline_single_running ON public.pipeline_runs ((status)) WHERE status='running';
