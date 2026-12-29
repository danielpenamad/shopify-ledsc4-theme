-- Retirada de las claves legacy (anon / service_role).
--
-- invoke_edge_function(with_auth => true) acepta ahora tanto la anon legacy
-- como la clave publicable nueva en private.config.supabase_anon_key.
-- Aplicar esta migración no cambia nada mientras el valor siga siendo el
-- JWT legacy. El cambio de valor es un UPDATE manual posterior:
--   update private.config set value = '<sb_publishable_…>'
--   where key = 'supabase_anon_key';

CREATE OR REPLACE FUNCTION private.invoke_edge_function(
  function_name text,
  payload jsonb DEFAULT '{}'::jsonb,
  with_auth boolean DEFAULT false
)
RETURNS bigint
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  project_url text;
  anon_key text;
  request_headers jsonb;
  request_id bigint;
BEGIN
  SELECT value INTO project_url
  FROM private.config
  WHERE key = 'supabase_url';
  IF project_url IS NULL OR project_url = '' THEN
    RAISE EXCEPTION 'supabase_url no configurado en private.config';
  END IF;

  request_headers := jsonb_build_object('Content-Type', 'application/json');

  IF with_auth THEN
    SELECT value INTO anon_key
    FROM private.config
    WHERE key = 'supabase_anon_key';
    IF anon_key IS NULL OR anon_key = '' OR anon_key = 'REPLACE_ME_AFTER_MERGE' THEN
      RAISE EXCEPTION 'supabase_anon_key no configurado o es placeholder en private.config — UPDATE manualmente tras aplicar la migración';
    END IF;
    IF anon_key LIKE 'eyJ%' THEN
      -- Legacy (JWT).
      request_headers := request_headers
        || jsonb_build_object('Authorization', 'Bearer ' || anon_key);
    ELSE
      -- Clave publicable (sb_publishable_…): no es JWT, va en `apikey`.
      request_headers := request_headers
        || jsonb_build_object('apikey', anon_key);
    END IF;
  END IF;

  SELECT net.http_post(
    url := project_url || '/functions/v1/' || function_name,
    headers := request_headers,
    body := payload,
    timeout_milliseconds := 30000
  ) INTO request_id;

  RETURN request_id;
END;
$$;

COMMENT ON FUNCTION private.invoke_edge_function(text, jsonb, boolean) IS
  'Llama a una edge function de este proyecto. with_auth=true autentica con private.config.supabase_anon_key: clave publicable en `apikey`, o anon legacy (JWT) como Authorization: Bearer. Necesario para edge functions con verify_jwt=true.';
