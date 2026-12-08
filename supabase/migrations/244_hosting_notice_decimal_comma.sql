-- =============================================================================
-- 244 · Aviso de cambio de modalidad de hosting: importes con coma decimal.
--
-- Encontrado en la batería E2E (docs/qa/informe-e2e.md): el aviso al cliente decía
-- «24.90 €» porque to_char(…, 'FM999990D00') usa lc_numeric de la base (en_US.UTF-8
-- en producción y en local). Se fija el formato español sin depender de la configuración
-- regional. Solo cambia el texto de los avisos nuevos; los ya enviados no se tocan.
--
-- Reversión: volver a aplicar la definición de la 242 (sección del aviso), es decir,
-- sustituir public.es_money(x) por to_char(x, 'FM999990D00').
-- =============================================================================
BEGIN;

CREATE OR REPLACE FUNCTION public.es_money(p_value numeric)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path TO 'public', 'pg_temp'
AS $$
    SELECT replace(to_char(round(COALESCE(p_value, 0), 2), 'FM999999990.00'), '.', ',');
$$;
COMMENT ON FUNCTION public.es_money(numeric) IS 'Importe con dos decimales y coma decimal (24,90), sin depender de lc_numeric (244).';
REVOKE ALL ON FUNCTION public.es_money(numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.es_money(numeric) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.notify_hosting_tier_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_impact jsonb := NEW.economic_impact;
    v_msg text;
BEGIN
    IF NEW.from_tier IS NULL OR NOT COALESCE((v_impact ->> 'billable')::boolean, false) THEN RETURN NULL; END IF;
    v_msg := 'La modalidad de hosting de tu proyecto pasa de ' || public.hosting_tier_label(NEW.from_tier) || ' a '
             || public.hosting_tier_label(NEW.to_tier) || '. ';
    IF COALESCE((v_impact ->> 'changes_fee')::boolean, false) THEN
        v_msg := v_msg || 'Tu cuota mensual de hosting pasará de '
                 || public.es_money(COALESCE((v_impact ->> 'before_monthly_price')::numeric, 0)) || ' € a '
                 || public.es_money(COALESCE((v_impact ->> 'after_monthly_price')::numeric, 0)) || ' € (IVA incluido)'
                 || COALESCE(' a partir del ' || to_char((v_impact ->> 'effective_from')::date, 'DD/MM/YYYY'), '')
                 || '. Las facturas ya emitidas no cambian.';
    ELSE
        v_msg := v_msg || 'Tu cuota mensual de hosting no cambia.';
    END IF;
    UPDATE public.project_hosting_tier_changes SET client_notified_at = now() WHERE id = NEW.id AND client_notified_at IS NULL;
    PERFORM public.notify_project_client_users(NEW.project_id, 'Cambio en tu modalidad de hosting', v_msg,
        jsonb_build_object('kind', 'hosting_tier_change', 'change_id', NEW.id), 'hosting-tier-change:' || NEW.id::text);
    RETURN NULL;
END;
$function$;

DO $$
BEGIN
    IF public.es_money(24.9) <> '24,90' OR public.es_money(1234.5) <> '1234,50' THEN
        RAISE EXCEPTION 'es_money no da el formato esperado';
    END IF;
    IF (SELECT prosrc FROM pg_proc WHERE oid = 'public.notify_hosting_tier_change'::regproc) LIKE '%D00%' THEN
        RAISE EXCEPTION 'El aviso sigue usando el separador decimal de la configuración regional';
    END IF;
END $$;

COMMIT;
