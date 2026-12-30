-- Answers the `visa-check` Edge Function got from the Travel Buddy API, kept
-- for a day (as long as their guide allows). A group going to the same place
-- on the same passport shares one request, which matters on a monthly quota.
-- Holds country pairs only, nothing about who asked.

CREATE TABLE IF NOT EXISTS public.visa_rules_cache (
    passport    text NOT NULL,           -- ISO alpha-2
    destination text NOT NULL,           -- ISO alpha-2
    data        jsonb NOT NULL,
    fetched_at  timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (passport, destination)
);

-- RLS on with no policies: only the Edge Function's service-role client
-- can read or write, like destination_images.
ALTER TABLE public.visa_rules_cache ENABLE ROW LEVEL SECURITY;

NOTIFY pgrst, 'reload schema';
