SELECT 1 n, CASE WHEN (SELECT proconfig FROM pg_proc WHERE oid = 'public.hosting_pending_setup_message()'::regprocedure) @> ARRAY['search_path=public, pg_temp'] THEN 'OK' ELSE 'FALLO' END res,
       'search_path fijado' name, (SELECT proconfig::text FROM pg_proc WHERE oid = 'public.hosting_pending_setup_message()'::regprocedure) detail
UNION ALL
SELECT 2, CASE WHEN public.hosting_pending_setup_message() LIKE 'Pendiente de configurar:%' THEN 'OK' ELSE 'FALLO' END, 'el texto no cambia', NULL;
