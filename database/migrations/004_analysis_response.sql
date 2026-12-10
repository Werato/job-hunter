ALTER TABLE public.job_analysis ADD COLUMN IF NOT EXISTS raw_response text;
ALTER TABLE public.pipeline_errors ADD COLUMN IF NOT EXISTS raw_response text;
