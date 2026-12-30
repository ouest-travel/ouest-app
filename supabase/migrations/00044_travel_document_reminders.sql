-- Travel document reminders.
--
-- As a trip abroad gets close, each traveller who hasn't ticked off everything
-- on their documents checklist is reminded 30, 14, 3 and 1 days before it starts. The
-- first has to be weeks ahead: a Schengen visa, for one, must be applied for at
-- least 15 days before the trip. The last two catch what's been forgotten.
--
-- 1. trip_document_status: what each traveller has ticked off for a trip. No
--    row until the first tick.
-- 2. Adding a country to a trip makes every checklist unfinished again, since
--    the new country may need documents nobody has checked. A new passport
--    country starts it over.
-- 3. A daily job writes the reminders. The INSERT into notifications sends the
--    push, as it does for every other notification.
--
-- Only trips with a country other than the traveller's own are included. The
-- database doesn't know visa rules (the app looks those up live), so this
-- can't tell a visa-free trip from one that needs a visa. A trip with no
-- countries set gets no reminder.

-- ============================================================
-- 1. What each traveller has ticked off
-- ============================================================
CREATE TABLE IF NOT EXISTS public.trip_document_status (
    trip_id     uuid NOT NULL REFERENCES public.trips(id) ON DELETE CASCADE,
    user_id     uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    -- Item ids made by the app: passport, visa:VN, registration:TH:TDAC
    done        text[] NOT NULL DEFAULT '{}' CHECK (cardinality(done) <= 200),
    -- What reminders say is left, like "Vietnam eVisa". Written by the app, which
    -- knows what the trip needs. Empty ends the reminders. NULL means the trip
    -- changed and the list needs checking again.
    remaining   text[] CHECK (cardinality(remaining) <= 200),
    PRIMARY KEY (trip_id, user_id)
);

ALTER TABLE public.trip_document_status ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Travellers can view their own document status" ON public.trip_document_status;
CREATE POLICY "Travellers can view their own document status"
    ON public.trip_document_status FOR SELECT TO authenticated
    USING (user_id = auth.uid());

DROP POLICY IF EXISTS "Members can start their own document checklist" ON public.trip_document_status;
CREATE POLICY "Members can start their own document checklist"
    ON public.trip_document_status FOR INSERT TO authenticated
    WITH CHECK (user_id = auth.uid() AND public.is_trip_member(trip_id, auth.uid()));

DROP POLICY IF EXISTS "Members can update their own document checklist" ON public.trip_document_status;
CREATE POLICY "Members can update their own document checklist"
    ON public.trip_document_status FOR UPDATE TO authenticated
    USING (user_id = auth.uid())
    WITH CHECK (user_id = auth.uid() AND public.is_trip_member(trip_id, auth.uid()));

ALTER TABLE public.notification_preferences
    ADD COLUMN IF NOT EXISTS travel_reminders boolean NOT NULL DEFAULT true;

-- ============================================================
-- 2. A new country or passport means checking again
-- ============================================================
-- to_jsonb, as in 00035, because country_codes was added outside these files.
CREATE OR REPLACE FUNCTION public.reset_trip_document_status()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    _old jsonb := COALESCE(NULLIF(to_jsonb(OLD)->'country_codes', 'null'::jsonb), '[]'::jsonb);
    _new jsonb := COALESCE(NULLIF(to_jsonb(NEW)->'country_codes', 'null'::jsonb), '[]'::jsonb);
BEGIN
    IF NOT (_old @> _new) THEN
        UPDATE public.trip_document_status SET remaining = NULL WHERE trip_id = NEW.id;
    END IF;
    RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_reset_trip_document_status ON public.trips;
CREATE TRIGGER trg_reset_trip_document_status
    AFTER UPDATE ON public.trips
    FOR EACH ROW EXECUTE FUNCTION public.reset_trip_document_status();

CREATE OR REPLACE FUNCTION public.clear_document_status_for_new_passport()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    DELETE FROM public.trip_document_status WHERE user_id = NEW.id;
    RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_clear_document_status_for_new_passport ON public.profiles;
CREATE TRIGGER trg_clear_document_status_for_new_passport
    AFTER UPDATE ON public.profiles
    FOR EACH ROW
    WHEN (OLD.nationality IS DISTINCT FROM NEW.nationality)
    EXECUTE FUNCTION public.clear_document_status_for_new_passport();

-- ============================================================
-- 3. The reminders
-- ============================================================
-- Profiles store nationality as alpha-3 ("CAN") and trips store countries as
-- alpha-2 ("CA"). Same list as CountryHelper.swift.
CREATE OR REPLACE FUNCTION public.country_alpha2(_code text)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
    SELECT COALESCE('{
        "AFG":"AF","AGO":"AO","ALB":"AL","AND":"AD","ARE":"AE","ARG":"AR","ARM":"AM","ATG":"AG",
        "AUS":"AU","AUT":"AT","AZE":"AZ","BDI":"BI","BEL":"BE","BEN":"BJ","BFA":"BF","BGD":"BD",
        "BGR":"BG","BHR":"BH","BHS":"BS","BIH":"BA","BLR":"BY","BLZ":"BZ","BOL":"BO","BRA":"BR",
        "BRB":"BB","BRN":"BN","BTN":"BT","BWA":"BW","CAF":"CF","CAN":"CA","CHE":"CH","CHL":"CL",
        "CHN":"CN","CIV":"CI","CMR":"CM","COD":"CD","COG":"CG","COL":"CO","COM":"KM","CPV":"CV",
        "CRI":"CR","CUB":"CU","CYP":"CY","CZE":"CZ","DEU":"DE","DJI":"DJ","DMA":"DM","DNK":"DK",
        "DOM":"DO","DZA":"DZ","ECU":"EC","EGY":"EG","ERI":"ER","ESP":"ES","EST":"EE","ETH":"ET",
        "FIN":"FI","FJI":"FJ","FRA":"FR","FSM":"FM","GAB":"GA","GBR":"GB","GEO":"GE","GHA":"GH",
        "GIN":"GN","GMB":"GM","GNB":"GW","GNQ":"GQ","GRC":"GR","GRD":"GD","GTM":"GT","GUY":"GY",
        "HND":"HN","HRV":"HR","HTI":"HT","HUN":"HU","IDN":"ID","IND":"IN","IRL":"IE","IRN":"IR",
        "IRQ":"IQ","ISL":"IS","ISR":"IL","ITA":"IT","JAM":"JM","JOR":"JO","JPN":"JP","KAZ":"KZ",
        "KEN":"KE","KGZ":"KG","KHM":"KH","KIR":"KI","KNA":"KN","KOR":"KR","KWT":"KW","LAO":"LA",
        "LBN":"LB","LBR":"LR","LBY":"LY","LCA":"LC","LIE":"LI","LKA":"LK","LSO":"LS","LTU":"LT",
        "LUX":"LU","LVA":"LV","MAR":"MA","MCO":"MC","MDA":"MD","MDG":"MG","MDV":"MV","MEX":"MX",
        "MHL":"MH","MKD":"MK","MLI":"ML","MLT":"MT","MMR":"MM","MNE":"ME","MNG":"MN","MOZ":"MZ",
        "MRT":"MR","MUS":"MU","MWI":"MW","MYS":"MY","NAM":"NA","NER":"NE","NGA":"NG","NIC":"NI",
        "NLD":"NL","NOR":"NO","NPL":"NP","NRU":"NR","NZL":"NZ","OMN":"OM","PAK":"PK","PAN":"PA",
        "PER":"PE","PHL":"PH","PLW":"PW","PNG":"PG","POL":"PL","PRK":"KP","PRT":"PT","PRY":"PY",
        "PSE":"PS","QAT":"QA","ROU":"RO","RUS":"RU","RWA":"RW","SAU":"SA","SDN":"SD","SEN":"SN",
        "SGP":"SG","SLB":"SB","SLE":"SL","SLV":"SV","SMR":"SM","SOM":"SO","SRB":"RS","SSD":"SS",
        "STP":"ST","SUR":"SR","SVK":"SK","SVN":"SI","SWE":"SE","SWZ":"SZ","SYC":"SC","SYR":"SY",
        "TCD":"TD","TGO":"TG","THA":"TH","TJK":"TJ","TKM":"TM","TLS":"TL","TON":"TO","TTO":"TT",
        "TUN":"TN","TUR":"TR","TUV":"TV","TWN":"TW","TZA":"TZ","UGA":"UG","UKR":"UA","URY":"UY",
        "USA":"US","UZB":"UZ","VAT":"VA","VCT":"VC","VEN":"VE","VNM":"VN","VUT":"VU","WSM":"WS",
        "YEM":"YE","ZAF":"ZA","ZMB":"ZM","ZWE":"ZW"
    }'::jsonb ->> upper(_code), upper(_code));
$$;

-- Sent as `new_activity` with `kind: travel_documents`, like trip edits, so
-- app builds that only know the original types still show it and open the trip.
-- `type` is in the data because the app needs it there to act on a push tap.
CREATE OR REPLACE FUNCTION public.send_travel_document_reminders(
    _today date DEFAULT (now() AT TIME ZONE 'UTC')::date
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    _row RECORD;
BEGIN
    FOR _row IN
        SELECT t.id AS trip_id, t.title, t.start_date, m.user_id,
               t.start_date - _today AS days_before,
               (SELECT s.remaining FROM public.trip_document_status s
                WHERE s.trip_id = t.id AND s.user_id = m.user_id) AS remaining
        FROM public.trips t
        JOIN public.trip_members m ON m.trip_id = t.id
        JOIN public.profiles p ON p.id = m.user_id
        WHERE t.start_date - _today IN (30, 14, 3, 1)
          AND t.status <> 'completed'
          AND EXISTS (
              SELECT 1
              FROM jsonb_array_elements_text(
                  COALESCE(NULLIF(to_jsonb(t)->'country_codes', 'null'::jsonb), '[]'::jsonb)
              ) AS c(code)
              WHERE public.country_alpha2(c.code)
                    IS DISTINCT FROM public.country_alpha2(NULLIF(p.nationality, ''))
          )
          AND NOT EXISTS (
              SELECT 1 FROM public.trip_document_status s
              WHERE s.trip_id = t.id AND s.user_id = m.user_id AND s.remaining = '{}'
          )
          -- Running the job twice in a day sends nothing new. The start date
          -- is part of the check so a trip that moves is reminded again.
          AND NOT EXISTS (
              SELECT 1 FROM public.notifications n
              WHERE n.user_id = m.user_id
                AND n.data @> jsonb_build_object(
                    'kind', 'travel_documents',
                    'trip_id', t.id,
                    'start_date', t.start_date,
                    'days_before', (t.start_date - _today)::text
                )
          )
    LOOP
        CONTINUE WHEN NOT public.should_notify(_row.user_id, 'travel_reminders');

        INSERT INTO public.notifications (user_id, type, title, body, data)
        VALUES (
            _row.user_id,
            'new_activity',
            public.pick_random_text(ARRAY[
                'Your trip is coming up ✈️',
                'Passport? Visa? Good vibes? 🌍',
                'Are your travel docs sorted? 🛂'
            ]),
            _row.title || ' starts '
                || CASE _row.days_before
                       WHEN 1 THEN 'tomorrow'
                       ELSE 'in ' || _row.days_before || ' days'
                   END
                || CASE
                       -- The first two, so the push isn't cut short.
                       WHEN _row.remaining IS NOT NULL
                           THEN '. Still to sort: ' || left(array_to_string(_row.remaining[1:2], ', '), 100)
                               || CASE WHEN cardinality(_row.remaining) > 2
                                       THEN ' and ' || cardinality(_row.remaining) - 2 || ' more.'
                                       ELSE '.'
                                  END
                               || CASE WHEN _row.days_before >= 14 THEN ' Some can take weeks.' ELSE '' END
                       WHEN _row.days_before >= 14
                           THEN '. Visas can take weeks, so check what you need now.'
                       ELSE '. Check your passport, visas and entry requirements.'
                   END,
            jsonb_build_object(
                'type', 'new_activity',
                'kind', 'travel_documents',
                'trip_id', _row.trip_id,
                'start_date', _row.start_date,
                'days_before', _row.days_before::text
            )
        );
    END LOOP;
END;
$$;

-- Only the scheduler runs this. Without the revoke any signed-in user could
-- call it through the API.
REVOKE EXECUTE ON FUNCTION public.send_travel_document_reminders(date) FROM PUBLIC, anon, authenticated;

-- ============================================================
-- 4. Schedule
-- ============================================================
-- Unschedule first so running this migration again never leaves two copies.
SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname = 'travel-document-reminders';

-- 15:00 UTC: morning across North America, afternoon in Europe.
SELECT cron.schedule(
    'travel-document-reminders',
    '0 15 * * *',
    'SELECT public.send_travel_document_reminders()'
);

NOTIFY pgrst, 'reload schema';
