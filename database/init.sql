--
-- PostgreSQL database dump
--

\restrict 3AR4OkgzSO3MBIIaRpt2ZDIcUV0W0DzXLpH6KOiEnW1YXJpdGOgCW2wjH0dkMPr

-- Dumped from database version 17.12 (Debian 17.12-1.pgdg13+1)
-- Dumped by pg_dump version 17.12 (Debian 17.12-1.pgdg13+1)

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: candidate_profiles; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.candidate_profiles (
    profile_id integer NOT NULL,
    profile_name text NOT NULL,
    professional_data jsonb NOT NULL,
    preferences jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: candidate_profiles_profile_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.candidate_profiles ALTER COLUMN profile_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.candidate_profiles_profile_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: cv_versions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.cv_versions (
    cv_id integer NOT NULL,
    profile_id integer NOT NULL,
    target_role text NOT NULL,
    version integer DEFAULT 1 NOT NULL,
    cv_content text NOT NULL,
    file_path text,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: cv_versions_cv_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.cv_versions ALTER COLUMN cv_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.cv_versions_cv_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: job_analysis; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.job_analysis (
    job_id text NOT NULL,
    source text NOT NULL,
    profile_id integer NOT NULL,
    result jsonb NOT NULL,
    diagnostics jsonb,
    analyzed_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: jobs; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.jobs (
    job_id text NOT NULL,
    source text NOT NULL,
    title text NOT NULL,
    company text,
    location text,
    url text,
    published_at timestamp with time zone,
    description text,
    fetched_at timestamp with time zone DEFAULT now() NOT NULL,
    details_status text DEFAULT 'pending'::text NOT NULL,
    details_fetched_at timestamp with time zone
);


--
-- Name: candidate_profiles candidate_profiles_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.candidate_profiles
    ADD CONSTRAINT candidate_profiles_pkey PRIMARY KEY (profile_id);


--
-- Name: cv_versions cv_versions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cv_versions
    ADD CONSTRAINT cv_versions_pkey PRIMARY KEY (cv_id);


--
-- Name: cv_versions cv_versions_profile_id_target_role_version_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cv_versions
    ADD CONSTRAINT cv_versions_profile_id_target_role_version_key UNIQUE (profile_id, target_role, version);


--
-- Name: job_analysis job_analysis_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.job_analysis
    ADD CONSTRAINT job_analysis_pkey PRIMARY KEY (job_id, source, profile_id);


--
-- Name: jobs jobs_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.jobs
    ADD CONSTRAINT jobs_pkey PRIMARY KEY (source, job_id);


--
-- Name: cv_versions cv_versions_profile_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cv_versions
    ADD CONSTRAINT cv_versions_profile_id_fkey FOREIGN KEY (profile_id) REFERENCES public.candidate_profiles(profile_id);


--
-- PostgreSQL database dump complete
--

\unrestrict 3AR4OkgzSO3MBIIaRpt2ZDIcUV0W0DzXLpH6KOiEnW1YXJpdGOgCW2wjH0dkMPr

