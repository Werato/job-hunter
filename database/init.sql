-- Job Hunter: current schema for a fresh PostgreSQL installation.
-- Existing installations are upgraded through database/migrations.
CREATE TABLE public.candidate_profiles (
    profile_id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    profile_name text NOT NULL,
    professional_data jsonb NOT NULL,
    preferences jsonb NOT NULL DEFAULT '{}'::jsonb,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.jobs (
    source text NOT NULL,
    job_id text NOT NULL,
    title text NOT NULL,
    company text,
    location text,
    url text,
    application_url text,
    published_at timestamptz,
    description text,
    fetched_at timestamptz NOT NULL DEFAULT now(),
    details_status text NOT NULL DEFAULT 'pending',
    details_fetched_at timestamptz,
    PRIMARY KEY (source, job_id)
);

CREATE TABLE public.job_analysis (
    job_id text NOT NULL,
    source text NOT NULL,
    profile_id integer NOT NULL,
    result jsonb NOT NULL,
    raw_response text,
    diagnostics jsonb,
    analyzed_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (job_id, source, profile_id),
    CONSTRAINT job_analysis_job_fk FOREIGN KEY (source, job_id)
        REFERENCES public.jobs (source, job_id),
    CONSTRAINT job_analysis_profile_fk FOREIGN KEY (profile_id)
        REFERENCES public.candidate_profiles (profile_id)
);

CREATE TABLE public.application_drafts (
    source text NOT NULL,
    job_id text NOT NULL,
    profile_id integer NOT NULL,
    cover_letter text NOT NULL,
    cv_path text,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (source, job_id, profile_id),
    CONSTRAINT application_drafts_analysis_fk FOREIGN KEY (job_id, source, profile_id)
        REFERENCES public.job_analysis (job_id, source, profile_id)
);

CREATE TABLE public.pipeline_runs (
    run_id text PRIMARY KEY,
    started_at timestamptz NOT NULL DEFAULT now(),
    finished_at timestamptz,
    status text NOT NULL DEFAULT 'running',
    summary jsonb NOT NULL DEFAULT '{}'::jsonb
);

CREATE TABLE public.pipeline_errors (
    error_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    run_id text REFERENCES public.pipeline_runs (run_id),
    stage text NOT NULL,
    message text NOT NULL,
    raw_response text,
    created_at timestamptz NOT NULL DEFAULT now()
);
-- Keep constraint names consistent with migrations.
ALTER TABLE public.pipeline_errors RENAME CONSTRAINT pipeline_errors_run_id_fkey TO pipeline_errors_run_fk;

CREATE INDEX job_analysis_profile_idx ON public.job_analysis (profile_id);
CREATE INDEX pipeline_errors_run_idx ON public.pipeline_errors (run_id);
CREATE INDEX jobs_fetched_at_idx ON public.jobs (fetched_at DESC);
CREATE UNIQUE INDEX pipeline_single_running ON public.pipeline_runs (status) WHERE status = 'running';
ALTER TABLE public.jobs CLUSTER ON jobs_pkey;
