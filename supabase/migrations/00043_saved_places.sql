-- My Pins: places a user saves to use on a later trip.
--
-- Private to the owner: no trip member, follower or anonymous visitor can
-- read another person's pins.

CREATE TABLE IF NOT EXISTS public.saved_places (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id     uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    name        text NOT NULL CHECK (char_length(name) BETWEEN 1 AND 160),
    address     text,
    city        text,
    latitude    double precision,
    longitude   double precision,
    category    text NOT NULL DEFAULT 'other'
                CHECK (category IN ('food', 'transport', 'activity', 'accommodation', 'other')),
    note        text CHECK (char_length(note) <= 500),
    created_at  timestamptz NOT NULL DEFAULT now()
);

-- One pin per place per person. The city keeps two places apart when they
-- share a name and have no address.
DROP INDEX IF EXISTS public.idx_saved_places_unique;
CREATE UNIQUE INDEX IF NOT EXISTS idx_saved_places_unique
    ON public.saved_places (user_id, lower(name), lower(coalesce(address, '')), lower(coalesce(city, '')));

ALTER TABLE public.saved_places ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Owners manage their pins" ON public.saved_places;
CREATE POLICY "Owners manage their pins"
    ON public.saved_places FOR ALL TO authenticated
    USING (user_id = auth.uid())
    WITH CHECK (user_id = auth.uid());

NOTIFY pgrst, 'reload schema';
