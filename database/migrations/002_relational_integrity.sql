-- Preserve natural job identity and enforce relationships without deleting data.
DO $$ BEGIN
 IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public.job_analysis'::regclass AND conname='job_analysis_job_fk') THEN
  ALTER TABLE public.job_analysis ADD CONSTRAINT job_analysis_job_fk FOREIGN KEY (source,job_id) REFERENCES public.jobs(source,job_id);
 END IF;
 IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public.job_analysis'::regclass AND conname='job_analysis_profile_fk') THEN
  ALTER TABLE public.job_analysis ADD CONSTRAINT job_analysis_profile_fk FOREIGN KEY (profile_id) REFERENCES public.candidate_profiles(profile_id);
 END IF;
 IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public.application_drafts'::regclass AND conname='application_drafts_analysis_fk') THEN
  ALTER TABLE public.application_drafts ADD CONSTRAINT application_drafts_analysis_fk FOREIGN KEY (job_id,source,profile_id) REFERENCES public.job_analysis(job_id,source,profile_id);
 END IF;
 IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public.pipeline_errors'::regclass AND conname='pipeline_errors_run_fk') THEN
  ALTER TABLE public.pipeline_errors ADD CONSTRAINT pipeline_errors_run_fk FOREIGN KEY (run_id) REFERENCES public.pipeline_runs(run_id);
 END IF;
END $$;
CREATE INDEX IF NOT EXISTS job_analysis_profile_idx ON public.job_analysis(profile_id);
CREATE INDEX IF NOT EXISTS pipeline_errors_run_idx ON public.pipeline_errors(run_id);
CREATE INDEX IF NOT EXISTS jobs_fetched_at_idx ON public.jobs(fetched_at DESC);
-- Record the preferred physical clustering index; no recurring table rewrite.
ALTER TABLE public.jobs CLUSTER ON jobs_pkey;
