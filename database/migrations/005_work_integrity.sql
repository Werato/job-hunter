ALTER TABLE public.jobs ADD COLUMN listing_description text;
ALTER TABLE public.job_analysis ADD COLUMN input_revision text;
ALTER TABLE public.application_drafts
    ADD COLUMN input_revision text,
    ADD COLUMN raw_response text,
    ADD COLUMN updated_at timestamptz NOT NULL DEFAULT now();
ALTER TABLE public.pipeline_runs ADD COLUMN trigger_mode text NOT NULL DEFAULT 'legacy'
    CHECK (trigger_mode IN ('legacy', 'manual', 'scheduled'));

-- Legacy rows remain readable. Constraints apply to new and updated rows.
ALTER TABLE public.candidate_profiles ADD CONSTRAINT candidate_profile_json
    CHECK (jsonb_typeof(professional_data) = 'object' AND professional_data <> '{}'::jsonb
       AND jsonb_typeof(preferences) = 'object' AND btrim(profile_name) <> '') NOT VALID;
ALTER TABLE public.jobs ADD CONSTRAINT jobs_details_status
    CHECK (details_status IN ('pending', 'done', 'unavailable')) NOT VALID;
ALTER TABLE public.pipeline_runs ADD CONSTRAINT runs_status
    CHECK (status IN ('running', 'completed', 'partial', 'failed')
       AND ((status = 'running') = (finished_at IS NULL))) NOT VALID;
ALTER TABLE public.job_analysis ADD CONSTRAINT analysis_json
    CHECK ((jsonb_typeof(result) = 'object'
        AND result->>'category' IN ('dotnet_backend','mlops','data_engineering','system_integration','devops','ai_engineering','sql_dba','other')
        AND result->>'seniority' IN ('intern','junior','middle','senior','lead','unknown')
        AND jsonb_typeof(result->'technical_match') = 'number'
        AND result->>'technical_match' ~ '^(100|[0-9]{1,2})$'
        AND jsonb_typeof(result->'recommend_apply') = 'boolean'
        AND jsonb_typeof(result->'matching_skills') = 'array'
        AND jsonb_typeof(result->'missing_or_unconfirmed_skills') = 'array'
        AND jsonb_typeof(result->'reason') = 'string'
        AND result->>'reason' ~ '[^[:space:]]'
        AND (diagnostics IS NULL OR jsonb_typeof(diagnostics) = 'object')) IS TRUE) NOT VALID;
ALTER TABLE public.application_drafts ADD CONSTRAINT nonblank_draft
    CHECK (cover_letter ~ '[^[:space:]]') NOT VALID;

CREATE TABLE public.pipeline_work (
    stage text NOT NULL CHECK (stage IN ('details', 'analysis', 'draft')),
    source text NOT NULL,
    job_id text NOT NULL,
    profile_id integer NOT NULL,
    input_revision text NOT NULL,
    claim_id text NOT NULL,
    attempts integer NOT NULL CHECK (attempts BETWEEN 1 AND 5),
    next_attempt timestamptz NOT NULL,
    PRIMARY KEY (stage, source, job_id, profile_id),
    FOREIGN KEY (source, job_id) REFERENCES public.jobs (source, job_id)
);

CREATE TABLE public.pipeline_events (
    run_id text NOT NULL REFERENCES public.pipeline_runs (run_id),
    stage text NOT NULL CHECK (stage IN ('collect', 'details', 'analysis', 'draft')),
    source text NOT NULL,
    job_id text NOT NULL,
    PRIMARY KEY (run_id, stage, source, job_id)
);

-- The original profile remains private in candidate_profiles.
CREATE FUNCTION public.model_profile(value jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE AS $$
SELECT CASE jsonb_typeof(value)
    WHEN 'object' THEN coalesce((
        SELECT jsonb_object_agg(key, public.model_profile(item))
        FROM jsonb_each(value) AS entry(key,item)
        WHERE lower(key) NOT IN ('contact','contacts','email','e_mail','phone','telephone',
            'mobile','street_address','home_address','postal_address','date_of_birth','dob')
    ), '{}'::jsonb)
    WHEN 'array' THEN coalesce((
        SELECT jsonb_agg(public.model_profile(item) ORDER BY i)
        FROM jsonb_array_elements(value) WITH ORDINALITY AS entry(item,i)
    ), '[]'::jsonb)
    ELSE value
END
$$;

CREATE VIEW public.job_profile_inputs AS
SELECT j.*, c.profile_id, m.professional_data, m.preferences,
       md5(jsonb_build_array(j.title,j.company,j.location,j.url,j.application_url,
                            j.description,m.professional_data,m.preferences,'analysis-v1')::text) AS input_revision
FROM public.jobs j CROSS JOIN public.candidate_profiles c
CROSS JOIN LATERAL (
    SELECT public.model_profile(c.professional_data) AS professional_data,
           public.model_profile(c.preferences) AS preferences
) m;
