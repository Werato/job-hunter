ALTER TABLE public.jobs ADD COLUMN IF NOT EXISTS application_url text;

-- Legacy CV records stay in cv_versions when the table already exists.
-- Fresh installs use local CV paths and do not create the legacy table.
