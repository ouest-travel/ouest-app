-- Authenticate the push trigger with its own secret instead of a project API key.
--
-- The push-notification function now accepts only requests whose x-push-secret
-- header matches its PUSH_TRIGGER_SECRET. Store the same value in the vault as
-- `push_trigger_secret` before running this; without it, no push is sent and
-- notifications still appear in the app.
--
-- Otherwise the same function as 00045 (adds `type` to every push). Run this
-- after 00045: running 00045 again later would undo it.

CREATE OR REPLACE FUNCTION public.send_push_for_notification()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, vault, net
AS $$
DECLARE
    project_url   text;
    push_secret   text;
    request_id    bigint;
BEGIN
    SELECT decrypted_secret INTO project_url
    FROM vault.decrypted_secrets
    WHERE name = 'project_url'
    LIMIT 1;

    SELECT decrypted_secret INTO push_secret
    FROM vault.decrypted_secrets
    WHERE name = 'push_trigger_secret'
    LIMIT 1;

    IF project_url IS NULL
       OR project_url = ''
       OR push_secret IS NULL
       OR push_secret = ''
    THEN
        RETURN NEW;
    END IF;

    SELECT net.http_post(
        url     := project_url || '/functions/v1/push-notification',
        headers := jsonb_build_object(
            'Content-Type', 'application/json',
            'x-push-secret', push_secret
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
