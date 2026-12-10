-- Input is a generated hex value supplied through psql standard input.
BEGIN;
SELECT pg_advisory_xact_lock(hashtext('job-hunter-runtime-role'));
SELECT format('CREATE ROLE jobhunter_runtime LOGIN PASSWORD %L', :'runtime_password')
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'jobhunter_runtime')
\gexec
SELECT format('ALTER ROLE jobhunter_runtime PASSWORD %L', :'runtime_password')
WHERE :'repair' = '1'
\gexec
GRANT CONNECT ON DATABASE jobhunter TO jobhunter_runtime;
GRANT USAGE ON SCHEMA public TO jobhunter_runtime;
GRANT SELECT ON public.candidate_profiles TO jobhunter_runtime;
GRANT SELECT, INSERT, UPDATE ON public.jobs, public.job_analysis,
    public.application_drafts, public.pipeline_runs TO jobhunter_runtime;
GRANT SELECT, INSERT ON public.pipeline_errors TO jobhunter_runtime;
GRANT SELECT, INSERT, UPDATE ON public.pipeline_work TO jobhunter_runtime;
GRANT SELECT, INSERT ON public.pipeline_events TO jobhunter_runtime;
GRANT SELECT ON public.job_profile_inputs TO jobhunter_runtime;
GRANT USAGE ON SEQUENCE public.pipeline_errors_error_id_seq TO jobhunter_runtime;
COMMIT;
