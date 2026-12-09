CREATE TEMP TABLE r (n int, ok boolean, name text, detail text) ON COMMIT DROP;
GRANT ALL ON r TO authenticated;
DO $$
DECLARE
    v_user uuid;
    v_company uuid;
    v_err text;
    v_n int;
BEGIN
    -- Un usuario cliente con aceptaciones de empresa.
    SELECT la.user_id, la.company_id INTO v_user, v_company
    FROM public.legal_acceptances la JOIN public.profiles p ON p.id = la.user_id
    WHERE la.company_id IS NOT NULL ORDER BY la.created_at LIMIT 1;
    INSERT INTO r VALUES (1, v_user IS NOT NULL, 'hay un usuario cliente con aceptaciones', v_company::text);

    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_user, 'role', 'authenticated')::text, true);
    SET LOCAL ROLE authenticated;

    BEGIN
        PERFORM ip FROM public.legal_acceptances LIMIT 1;
        v_err := NULL;
    EXCEPTION WHEN insufficient_privilege THEN v_err := SQLERRM; END;
    INSERT INTO r VALUES (2, v_err IS NOT NULL, 'el cliente no puede leer ip', v_err);

    BEGIN
        PERFORM user_agent FROM public.legal_acceptances LIMIT 1;
        v_err := NULL;
    EXCEPTION WHEN insufficient_privilege THEN v_err := SQLERRM; END;
    INSERT INTO r VALUES (3, v_err IS NOT NULL, 'el cliente no puede leer user_agent', v_err);

    BEGIN
        PERFORM * FROM public.legal_acceptances LIMIT 1;
        v_err := NULL;
    EXCEPTION WHEN insufficient_privilege THEN v_err := SQLERRM; END;
    INSERT INTO r VALUES (4, v_err IS NOT NULL, 'select * tampoco las expone', v_err);

    -- La consulta real del área de cliente (DashboardExtras) sigue funcionando.
    SELECT count(*) INTO v_n FROM (
        SELECT id, document_id, action_type, context, accepted_at, created_at
        FROM public.legal_acceptances WHERE user_id = v_user) s;
    INSERT INTO r VALUES (5, v_n > 0, 'la consulta del área de cliente sigue devolviendo filas', v_n::text);

    RESET ROLE;
END $$;
SELECT n, CASE WHEN ok THEN 'OK ' ELSE 'FALLO' END AS res, name, detail FROM r ORDER BY n;
