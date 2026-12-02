-- ============================================================
-- 183 — Remediación de auditoría: escritura directa por la API,
--        policies heredadas y notas internas de empresa
--
-- Verificado contra el código de modira-client, modira-employee,
-- modira-landing-clean (server y Edge Functions) el 28-nov-2026:
-- ninguna aplicación escribe directamente por PostgREST en projects,
-- invoices, companies, clients, budgets, automations,
-- project_milestones, project_updates ni payments. Todas las
-- escrituras pasan por RPC SECURITY DEFINER o por service_role.
--
-- Sin embargo authenticated tenía GRANT INSERT/UPDATE/DELETE de
-- tabla completa y algunas policies de cliente permitían:
--   P-01/P-02  que el propietario de un proyecto cambiara
--              change_requests_enabled/deadline, fechas o pusiera
--              company_id = NULL saltándose configure_project_change_requests;
--   M-1/P-05   que cualquier cliente creara/aprobara/borrara budgets;
--   M-2/P-04   que cualquier cliente editara/borrara las fichas clients
--              de su empresa (profile_id, cif_vat, email...);
--   M-3/P-06   que un compañero se apropiara de automations ajenas;
--   F-05/F-06  que un worker insertara facturas 'pagada' sin pago o
--              modificara IVA aprobado / Stripe de una empresa
--              saltándose las RPC con su flujo y auditoría.
--
-- Se retira la escritura directa (la autoridad queda en las RPC) y
-- se eliminan las policies de escritura de cliente que solo eran una
-- vía latente. Las policies RBAC de worker se conservan: siguen
-- protegiendo si algún día se vuelve a conceder escritura directa.
--
-- C-01/F-03: companies.worker_notes (notas internas) era legible por
-- el cliente con SELECT directo. Se trasladan a una tabla propia sin
-- acceso por API; las RPC get_/set_company_worker_notes* (las únicas
-- que usa el backoffice) pasan a leerla. Los datos se copian antes de
-- vaciar la columna antigua: no se pierde información.
-- ============================================================

BEGIN;

-- ============================================================
-- 1. RETIRAR ESCRITURA DIRECTA POR LA API
-- ============================================================

REVOKE INSERT, UPDATE, DELETE ON TABLE
    public.projects,
    public.invoices,
    public.companies,
    public.clients,
    public.budgets,
    public.automations,
    public.project_milestones,
    public.project_updates,
    public.payments
FROM authenticated, anon;


-- ============================================================
-- 2. POLICIES DE ESCRITURA DE CLIENTE HEREDADAS
-- ============================================================

-- projects: el alta de cliente usa create_project (SECURITY DEFINER)
-- y el cliente no edita proyectos.
DROP POLICY IF EXISTS projects_client_update_policy ON public.projects;
DROP POLICY IF EXISTS projects_insert_policy ON public.projects;

-- payments: policy ALL inerte y duplicada de payments_client_select.
DROP POLICY IF EXISTS payments_company_access ON public.payments;

-- budgets: se sustituye la policy ALL por lectura de la propia empresa.
DROP POLICY IF EXISTS budgets_company_access ON public.budgets;

CREATE POLICY budgets_client_select
    ON public.budgets
    FOR SELECT
    TO authenticated
    USING (
        public.current_user_is_active()
        AND NOT public.current_user_is_worker()
        AND company_id = public.current_user_company_id()
    );

-- clients: el portal no lee ni escribe clients. Se deja al cliente
-- únicamente la lectura de su propia ficha.
DROP POLICY IF EXISTS clients_company_access ON public.clients;

CREATE POLICY clients_client_select_own
    ON public.clients
    FOR SELECT
    TO authenticated
    USING (
        public.current_user_is_active()
        AND NOT public.current_user_is_worker()
        AND profile_id = auth.uid()
        AND company_id = public.current_user_company_id()
    );

-- automations: se conserva automations_client_select.
DROP POLICY IF EXISTS automations_client_insert ON public.automations;
DROP POLICY IF EXISTS automations_client_update ON public.automations;


-- ============================================================
-- 3. NOTAS INTERNAS DE EMPRESA EN TABLA SOLO-BACKOFFICE
-- ============================================================

CREATE TABLE IF NOT EXISTS public.company_worker_notes (
    company_id   UUID PRIMARY KEY
                 REFERENCES public.companies (id) ON DELETE CASCADE,
    worker_notes TEXT NOT NULL
                 CHECK (char_length(worker_notes) BETWEEN 1 AND 5000),
    updated_at   TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_by   UUID REFERENCES auth.users (id) ON DELETE SET NULL
);

CREATE INDEX IF NOT EXISTS idx_company_worker_notes_updated_by
    ON public.company_worker_notes (updated_by);

ALTER TABLE public.company_worker_notes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.company_worker_notes FORCE ROW LEVEL SECURITY;

-- Sin policies ni grants: acceso exclusivo por RPC SECURITY DEFINER.
REVOKE ALL ON TABLE public.company_worker_notes FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE public.company_worker_notes TO service_role;

COMMENT ON TABLE public.company_worker_notes IS
'Notas internas del equipo sobre una empresa. No visibles para clientes. Acceso solo mediante get_company_worker_notes* / set_company_worker_notes.';

-- Copiar las notas existentes antes de vaciar la columna antigua.
INSERT INTO public.company_worker_notes (company_id, worker_notes, updated_at)
SELECT c.id, BTRIM(c.worker_notes), COALESCE(c.updated_at, CURRENT_TIMESTAMP)
FROM public.companies c
WHERE NULLIF(BTRIM(c.worker_notes), '') IS NOT NULL
ON CONFLICT (company_id) DO NOTHING;

-- Comprobación: todas las notas no vacías se han copiado.
DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM public.companies c
        WHERE NULLIF(BTRIM(c.worker_notes), '') IS NOT NULL
          AND NOT EXISTS (
              SELECT 1
              FROM public.company_worker_notes n
              WHERE n.company_id = c.id
          )
    ) THEN
        RAISE EXCEPTION 'Copia de worker_notes incompleta; se aborta la migración.';
    END IF;
END;
$$;

-- El trigger de rate limit sobre companies.worker_notes deja de
-- tener sentido; el mismo límite pasa a set_company_worker_notes.
DROP TRIGGER IF EXISTS companies_worker_notes_rate_limit ON public.companies;

UPDATE public.companies
SET worker_notes = NULL
WHERE worker_notes IS NOT NULL;

ALTER TABLE public.companies
    DROP CONSTRAINT IF EXISTS companies_worker_notes_relocated;

ALTER TABLE public.companies
    ADD CONSTRAINT companies_worker_notes_relocated
    CHECK (worker_notes IS NULL);

COMMENT ON COLUMN public.companies.worker_notes IS
'OBSOLETA desde la migración 183: las notas internas viven en public.company_worker_notes. Se mantiene vacía por compatibilidad de esquema.';


CREATE OR REPLACE FUNCTION public.get_company_worker_notes(p_company_id uuid)
RETURNS text
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Usuario no autenticado.';
    END IF;

    PERFORM public.require_current_worker_permission('companies.read');

    IF p_company_id IS NULL THEN
        RAISE EXCEPTION 'La empresa es obligatoria.';
    END IF;

    RETURN (
        SELECT n.worker_notes
        FROM public.company_worker_notes n
        WHERE n.company_id = p_company_id
    );
END;
$function$;


CREATE OR REPLACE FUNCTION public.get_company_worker_notes_for_invoice(p_company_id uuid)
RETURNS text
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Usuario no autenticado.';
    END IF;

    IF NOT public.current_user_is_worker() THEN
        RAISE EXCEPTION 'Acceso denegado.';
    END IF;

    IF NOT (
        public.current_worker_has_permission('invoices.create')
        OR public.current_worker_has_permission('invoices.update')
    ) THEN
        RAISE EXCEPTION
            'No tienes permisos para consultar las notas de empresa desde facturas.';
    END IF;

    IF p_company_id IS NULL THEN
        RAISE EXCEPTION 'La empresa es obligatoria.';
    END IF;

    RETURN (
        SELECT n.worker_notes
        FROM public.company_worker_notes n
        WHERE n.company_id = p_company_id
    );
END;
$function$;


CREATE OR REPLACE FUNCTION public.get_company_worker_notes_for_quotation(p_company_id uuid)
RETURNS text
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Usuario no autenticado.';
    END IF;

    IF NOT public.current_user_is_worker() THEN
        RAISE EXCEPTION 'Acceso denegado.';
    END IF;

    IF NOT (
        public.current_worker_has_permission('quotations.create')
        OR public.current_worker_has_permission('quotations.update')
    ) THEN
        RAISE EXCEPTION
            'No tienes permisos para consultar las notas de empresa desde presupuestos.';
    END IF;

    IF p_company_id IS NULL THEN
        RAISE EXCEPTION 'La empresa es obligatoria.';
    END IF;

    RETURN (
        SELECT n.worker_notes
        FROM public.company_worker_notes n
        WHERE n.company_id = p_company_id
    );
END;
$function$;


CREATE OR REPLACE FUNCTION public.set_company_worker_notes(
    p_company_id uuid,
    p_worker_notes text
)
RETURNS public.companies
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_company public.companies;
    v_notes TEXT;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Usuario no autenticado.';
    END IF;

    PERFORM public.require_current_worker_permission('companies.update');

    IF p_company_id IS NULL THEN
        RAISE EXCEPTION 'La empresa es obligatoria.';
    END IF;

    v_notes := NULLIF(BTRIM(COALESCE(p_worker_notes, '')), '');

    IF v_notes IS NOT NULL AND LENGTH(v_notes) > 5000 THEN
        RAISE EXCEPTION 'Las notas de empresa no pueden superar 5000 caracteres.';
    END IF;

    SELECT *
    INTO v_company
    FROM public.companies
    WHERE id = p_company_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'La empresa no existe.';
    END IF;

    -- Mismo límite que aplicaba el trigger companies_worker_notes_rate_limit.
    PERFORM public.enforce_security_rate_limit(
        'companies:worker_notes:update:' || auth.uid()::TEXT,
        10,
        3600
    );

    IF v_notes IS NULL THEN
        DELETE FROM public.company_worker_notes
        WHERE company_id = p_company_id;
    ELSE
        INSERT INTO public.company_worker_notes (
            company_id, worker_notes, updated_at, updated_by
        )
        VALUES (
            p_company_id, v_notes, CURRENT_TIMESTAMP, auth.uid()
        )
        ON CONFLICT (company_id) DO UPDATE
        SET
            worker_notes = EXCLUDED.worker_notes,
            updated_at = EXCLUDED.updated_at,
            updated_by = EXCLUDED.updated_by;
    END IF;

    UPDATE public.companies
    SET updated_at = CURRENT_TIMESTAMP
    WHERE id = p_company_id
    RETURNING * INTO v_company;

    RETURN v_company;
END;
$function$;

COMMIT;
