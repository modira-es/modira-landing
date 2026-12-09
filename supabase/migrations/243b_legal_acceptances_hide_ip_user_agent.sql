-- ============================================================
-- 243b_legal_acceptances_hide_ip_user_agent.sql
-- Hallazgo de seguridad sobre 230: la política
-- legal_acceptances_company_contract_select permite a un usuario cliente leer las
-- aceptaciones contractuales de sus compañeros de empresa, y con ellas la IP y el
-- user agent de cada uno.
--
-- Arreglo: el rol authenticated deja de poder leer las columnas ip y user_agent
-- (privilegio por columna). Las políticas RLS no cambian: se siguen viendo las
-- mismas filas, sin esos dos datos.
--   - Ninguna pantalla del área de cliente ni del CRM lee esas columnas (revisado:
--     el cliente solo lee id, document_id, action_type, context, accepted_at y
--     created_at de sus propias aceptaciones; el CRM no consulta la tabla).
--   - Las funciones que escriben o anonimizan ip/user_agent son SECURITY DEFINER
--     (complete_registration_legal_requirements, submit_audit_request,
--     record_maintenance_legal_acceptances, record_company_dpa_acceptance,
--     record_contract_legal_acceptance, anonymize_account_for_erasure): no les afecta.
--   - El privilegio es por rol, así que los trabajadores tampoco leen ya esas dos
--     columnas por la API. Siguen en la base de datos como prueba legal
--     (service_role / SQL).
--   - Una columna que se añada en el futuro NO quedará legible para authenticated
--     hasta que se le conceda expresamente.
-- Reversión:
--   GRANT SELECT ON public.legal_acceptances TO authenticated;
-- ============================================================

BEGIN;

REVOKE SELECT ON public.legal_acceptances FROM authenticated;

DO $$
DECLARE
    v_cols text;
BEGIN
    SELECT string_agg(quote_ident(column_name), ', ' ORDER BY ordinal_position)
    INTO v_cols
    FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'legal_acceptances'
      AND column_name NOT IN ('ip', 'user_agent');
    EXECUTE format('GRANT SELECT (%s) ON public.legal_acceptances TO authenticated', v_cols);
END $$;

DO $$
BEGIN
    IF has_column_privilege('authenticated', 'public.legal_acceptances', 'ip', 'SELECT')
       OR has_column_privilege('authenticated', 'public.legal_acceptances', 'user_agent', 'SELECT') THEN
        RAISE EXCEPTION 'authenticated todavía puede leer ip o user_agent';
    END IF;
    IF NOT has_column_privilege('authenticated', 'public.legal_acceptances', 'accepted_at', 'SELECT') THEN
        RAISE EXCEPTION 'authenticated ha perdido columnas que sí debe leer';
    END IF;
END $$;

COMMIT;
