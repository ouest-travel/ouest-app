-- Tapping a push only opens the trip or profile it's about when the push says
-- what `type` it is, and most were sent without one: the type is a column on
-- notifications, not part of its `data`. Adds it to every push here, which also
-- fixes taps in app builds already on people's phones.
--
-- Otherwise the same function as 00029.

CREATE OR REPLACE FUNCTION public.send_push_for_notification()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, vault, net
AS $$
DECLARE
    project_url   text;
    service_key   text;
    request_id    bigint;
BEGIN
    SELECT decrypted_secret INTO project_url
    FROM vault.decrypted_secrets
    WHERE name = 'project_url'
    LIMIT 1;

    SELECT decrypted_secret INTO service_key
    FROM vault.decrypted_secrets
    WHERE name = 'service_role_key'
    LIMIT 1;

    IF project_url IS NULL
       OR project_url = ''
       OR service_key IS NULL
       OR service_key = ''
    THEN
        RETURN NEW;
    END IF;

    SELECT net.http_post(
        url     := project_url || '/functions/v1/push-notification',
        headers := jsonb_build_object(
            'Content-Type', 'application/json',
            'Authorization', 'Bearer ' || service_key
        ),
        body    := jsonb_build_object(
            'user_ids', jsonb_build_array(NEW.user_id::text),
            'title',    NEW.title,
            'body',     NEW.body,
            'data',     COALESCE(NEW.data, '{}'::jsonb) || jsonb_build_object('type', NEW.type)
        )
    )
    INTO request_id;

    RETURN NEW;
END;
$$;

NOTIFY pgrst, 'reload schema';
