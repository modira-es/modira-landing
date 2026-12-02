-- ============================================================
-- 190 — Lectura de perfiles por el personal (W-1, revisión final)
--
-- La única policy SELECT de profiles excluía a los workers, de modo
-- que en modira-employee:
--   * el servidor tRPC no podía leer el perfil del propio trabajador
--     (context.ts) y /admin devolvía siempre FORBIDDEN;
--   * presupuestos, facturas, empresas, soporte y el panel de admin
--     mostraban los datos del cliente vacíos.
--
-- Se permite:
--   1. a cualquier cuenta activa (cliente o worker) leer SU perfil;
--   2. a un worker activo leer perfiles cuando tiene un permiso de
--      lectura de un área que los muestra. El personal es global
--      (no multiempresa), igual que el resto de policies RBAC.
-- La escritura de profiles sigue cerrada (migración 182).
-- ============================================================

BEGIN;

DROP POLICY IF EXISTS profiles_select_own ON public.profiles;

CREATE POLICY profiles_select_own
    ON public.profiles
    FOR SELECT
    TO authenticated
    USING (
        public.current_user_is_active()
        AND id = auth.uid()
    );

DROP POLICY IF EXISTS profiles_worker_select ON public.profiles;

CREATE POLICY profiles_worker_select
    ON public.profiles
    FOR SELECT
    TO authenticated
    USING (
        public.current_user_is_worker()
        AND public.current_worker_has_any_permission(ARRAY[
            'clients.read',
            'companies.read',
            'projects.read',
            'quotations.read',
            'invoices.read',
            'support.read',
            'maintenance.read',
            'system.workers.read',
            'system.workers.manage'
        ])
    );

COMMIT;
