-- ============================================================
-- 181 — Seguimiento de la auditoría de seguridad de Supabase
--
-- Corrige únicamente hallazgos verificados contra la base real
-- (28-nov-2026). No cambia lógica de negocio ni firmas públicas.
--
--   1. update_project_by_worker__legacy_113(uuid,text,text,text)
--      quedó ejecutable por PUBLIC/anon/authenticated tras la 118
--      (CREATE OR REPLACE creó una función nueva con ACL por
--      defecto y no se repitió el REVOKE de la 113). Saltaba el
--      permiso RBAC projects.update del wrapper público.
--   2. Funciones de trigger ejecutables por anon/authenticated vía
--      /rest/v1/rpc. Los triggers no necesitan EXECUTE al
--      dispararse, solo al crearse.
--   3. Funciones auxiliares internas expuestas sin necesidad
--      (expense_requires_approval, generate_expense_number,
--      generate_invoice_number, generate_quotation_number,
--      maintenance_custom_proposal_security_limits).
--   4. get_company_recommended_iva permitía a cualquier usuario
--      autenticado leer el IVA recomendado y el UUID del trabajador
--      configurador de CUALQUIER empresa.
--   5. 10 funciones sin search_path fijo.
--   6. Bucket maintenance-invoices sin límite de tamaño ni MIME.
-- ============================================================

BEGIN;

-- ============================================================
-- 1. FUNCIÓN LEGACY ABIERTA
-- ============================================================

REVOKE ALL ON FUNCTION public.update_project_by_worker__legacy_113(
    uuid, text, text, text
) FROM PUBLIC, anon, authenticated;


-- ============================================================
-- 2. FUNCIONES DE TRIGGER NO LLAMABLES POR RPC
-- ============================================================

DO $$
DECLARE
    v_fn regprocedure;
BEGIN
    FOR v_fn IN
        SELECT p.oid::regprocedure
        FROM pg_proc p
        JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public'
          AND p.prokind = 'f'
          AND p.prorettype = 'trigger'::regtype
    LOOP
        EXECUTE format(
            'REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated',
            v_fn
        );
    END LOOP;
END;
$$;


-- ============================================================
-- 3. AUXILIARES INTERNAS
--
-- Sus únicos llamadores son funciones SECURITY DEFINER (propiedad
-- de postgres) o DEFAULT de columnas que solo se escriben desde
-- RPC SECURITY DEFINER. Ninguna aplicación las invoca por RPC.
-- ============================================================

REVOKE ALL ON FUNCTION public.expense_requires_approval(numeric, uuid)
    FROM PUBLIC, anon, authenticated;

REVOKE ALL ON FUNCTION public.generate_expense_number()
    FROM PUBLIC, anon, authenticated;

REVOKE ALL ON FUNCTION public.generate_invoice_number()
    FROM PUBLIC, anon, authenticated;

-- DEFAULT de quotations.numero_presupuesto: se mantiene para
-- authenticated (SECURITY INVOKER) y service_role.
REVOKE ALL ON FUNCTION public.generate_quotation_number()
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.generate_quotation_number()
    TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.maintenance_custom_proposal_security_limits()
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.maintenance_custom_proposal_security_limits()
    TO authenticated, service_role;


-- ============================================================
-- 4. IVA RECOMENDADO: SOLO LA PROPIA EMPRESA O UN TRABAJADOR
-- ============================================================

CREATE OR REPLACE FUNCTION public.get_company_recommended_iva(
    p_company_id uuid
)
RETURNS TABLE(
    iva_aplicado boolean,
    iva_porcentaje numeric,
    configured_by uuid,
    configured_at timestamp with time zone
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
    SELECT
        COALESCE(c.iva_recomendado_aplicado, TRUE),
        COALESCE(c.iva_recomendado_porcentaje, 21),
        c.iva_recomendado_updated_by,
        c.iva_recomendado_updated_at
    FROM public.companies c
    WHERE c.id = p_company_id
      AND public.current_user_is_active()
      AND (
          public.current_user_is_worker()
          OR c.id = public.current_user_company_id()
      );
$function$;

REVOKE ALL ON FUNCTION public.get_company_recommended_iva(uuid)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_company_recommended_iva(uuid)
    TO authenticated;


-- ============================================================
-- 5. SEARCH_PATH FIJO (todas son SECURITY INVOKER, sin extensiones)
-- ============================================================

DO $$
DECLARE
    v_fn regprocedure;
BEGIN
    FOR v_fn IN
        SELECT p.oid::regprocedure
        FROM pg_proc p
        JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public'
          AND p.proname IN (
              'sync_quotation_amounts',
              'calculate_maintenance_invoice_totals',
              'prevent_maintenance_invoice_delete',
              'require_maintenance_invoice_document',
              'generate_quotation_number',
              'update_updated_at_column',
              'protect_maintenance_invoice_issued_data',
              'maintenance_custom_proposal_security_limits',
              'is_live_maintenance_contract_status',
              'update_internal_task_updated_at'
          )
    LOOP
        EXECUTE format(
            'ALTER FUNCTION %s SET search_path = public, pg_temp',
            v_fn
        );
    END LOOP;
END;
$$;


-- ============================================================
-- 6. BUCKET maintenance-invoices: MISMA BARRERA QUE LOS DEMÁS
--
-- Los 31 objetos actuales son application/pdf (máx. ~22 KB) y
-- todas las políticas de subida ya exigen nombre *.pdf.
-- ============================================================

UPDATE storage.buckets
SET
    public = FALSE,
    file_size_limit = 20971520,
    allowed_mime_types = ARRAY['application/pdf']::TEXT[]
WHERE id = 'maintenance-invoices';


-- ============================================================
-- 7. COMPROBACIONES
-- ============================================================

DO $$
DECLARE
    v_bad integer;
BEGIN
    SELECT count(*) INTO v_bad
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.prokind = 'f'
      AND p.prorettype = 'trigger'::regtype
      AND (
          has_function_privilege('anon', p.oid, 'EXECUTE')
          OR has_function_privilege('authenticated', p.oid, 'EXECUTE')
      );
    IF v_bad > 0 THEN
        RAISE EXCEPTION '181 failed: % trigger functions still executable', v_bad;
    END IF;

    IF has_function_privilege(
        'authenticated',
        'public.update_project_by_worker__legacy_113(uuid,text,text,text)'::regprocedure,
        'EXECUTE'
    ) OR has_function_privilege(
        'anon',
        'public.update_project_by_worker__legacy_113(uuid,text,text,text)'::regprocedure,
        'EXECUTE'
    ) THEN
        RAISE EXCEPTION '181 failed: legacy project update still executable';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM storage.buckets
        WHERE id = 'maintenance-invoices'
          AND public = FALSE
          AND file_size_limit = 20971520
          AND allowed_mime_types = ARRAY['application/pdf']::TEXT[]
    ) THEN
        RAISE EXCEPTION '181 failed: maintenance-invoices bucket not hardened';
    END IF;

    SELECT count(*) INTO v_bad
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN (
          'sync_quotation_amounts',
          'calculate_maintenance_invoice_totals',
          'prevent_maintenance_invoice_delete',
          'require_maintenance_invoice_document',
          'generate_quotation_number',
          'update_updated_at_column',
          'protect_maintenance_invoice_issued_data',
          'maintenance_custom_proposal_security_limits',
          'is_live_maintenance_contract_status',
          'update_internal_task_updated_at'
      )
      AND (p.proconfig IS NULL
           OR NOT EXISTS (
               SELECT 1 FROM unnest(p.proconfig) c
               WHERE c LIKE 'search_path=%'
           ));
    IF v_bad > 0 THEN
        RAISE EXCEPTION '181 failed: % functions without search_path', v_bad;
    END IF;

    RAISE NOTICE '181 OK: audit follow-up hardening applied';
END;
$$;

COMMIT;
