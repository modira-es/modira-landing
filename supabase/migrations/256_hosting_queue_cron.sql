-- =============================================================================
-- 256 · Cron de la cola de cobro del hosting (hosting-stripe, acción process_queue)
-- =============================================================================
-- activate_project_service y los cambios de modalidad no llaman a Stripe: dejan una
-- solicitud en hosting_billing_requests (242). Hasta ahora solo la procesaba Dirección
-- a mano desde el CRM. Este trabajo la procesa cada 10 minutos.
--
-- La llamada lleva:
--   - Authorization: la clave anónima (pública) del proyecto, porque la función tiene
--     verify_jwt = true;
--   - x-modira-cron-secret: el secreto compartido con el secreto de la función
--     HOSTING_QUEUE_CRON_SECRET (sin él, process_queue exige un JWT de Dirección).
-- Los dos valores se guardan en Vault (hosting_queue_cron_secret y
-- hosting_queue_anon_key) fuera del repositorio, con un guion interno que no los
-- muestra. Si no existen, la
-- migración no programa nada (p. ej. en la pila local de pruebas) y avisa.
-- La URL es la del proyecto de producción, como en modira-ga4-sync y
-- modira-file-scan-purge.
-- Reversión: SELECT cron.unschedule('modira-hosting-queue');
-- =============================================================================

DO $$
BEGIN
    IF to_regnamespace('cron') IS NULL OR to_regnamespace('vault') IS NULL THEN
        RAISE NOTICE '256: sin pg_cron o Vault (pila local); no se programa el cron.';
        RETURN;
    END IF;
    IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'modira-hosting-queue') THEN
        PERFORM cron.unschedule('modira-hosting-queue');
    END IF;
    IF (SELECT count(*) FROM vault.secrets WHERE name IN ('hosting_queue_cron_secret', 'hosting_queue_anon_key')) < 2 THEN
        RAISE NOTICE '256: faltan los secretos de Vault de la cola de hosting; no se programa el cron.';
        RETURN;
    END IF;
    PERFORM cron.schedule(
        'modira-hosting-queue',
        '*/10 * * * *',
        $cmd$
    SELECT net.http_post(
        url := 'https://ddjlsuceyqhhfhuiexat.supabase.co/functions/v1/hosting-stripe',
        headers := jsonb_build_object(
            'Content-Type', 'application/json',
            'Authorization', 'Bearer ' || (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'hosting_queue_anon_key' LIMIT 1),
            'x-modira-cron-secret', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'hosting_queue_cron_secret' LIMIT 1)
        ),
        body := '{"action":"process_queue","limit":10}'::jsonb,
        timeout_milliseconds := 120000
    );
$cmd$);
END $$;
