-- =============================================================================
-- 248 · Número de ticket legible (T-00001).
--
-- Revisión de pantallas del 2026-12-08 (propuesta 5). La referencia de un ticket
-- eran los 8 primeros caracteres del UUID («#0aac8dd5»), difícil de dictar por
-- teléfono. Cada ticket tiene ahora un número correlativo, asignado por la base de
-- datos, que nadie puede cambiar. Los tickets existentes se numeran por fecha de
-- creación. El portal y el CRM lo muestran como «T-00001».
--
-- Reversión:
--   DROP TRIGGER support_tickets_protect_number ON public.support_tickets;
--   DROP FUNCTION public.support_tickets_protect_number();
--   ALTER TABLE public.support_tickets DROP COLUMN ticket_number;
--   DROP SEQUENCE public.support_ticket_number_seq;
-- =============================================================================
BEGIN;

CREATE SEQUENCE IF NOT EXISTS public.support_ticket_number_seq AS bigint START 1;

ALTER TABLE public.support_tickets ADD COLUMN IF NOT EXISTS ticket_number bigint;

-- Numeración de los existentes por orden de creación (desempate por id), sin disparar
-- los triggers de la tabla (es un relleno de datos, no un cambio de nadie).
SET LOCAL session_replication_role = replica;
WITH ordered AS (
    SELECT id, row_number() OVER (ORDER BY coalesce(created_at, fecha_creacion), id) AS n
      FROM public.support_tickets
     WHERE ticket_number IS NULL
)
UPDATE public.support_tickets t
   SET ticket_number = o.n + coalesce((SELECT max(ticket_number) FROM public.support_tickets), 0)
  FROM ordered o
 WHERE t.id = o.id;
SET LOCAL session_replication_role = origin;

SELECT setval('public.support_ticket_number_seq', greatest(coalesce((SELECT max(ticket_number) FROM public.support_tickets), 0), 1),
              (SELECT max(ticket_number) FROM public.support_tickets) IS NOT NULL);

ALTER SEQUENCE public.support_ticket_number_seq OWNED BY public.support_tickets.ticket_number;
ALTER TABLE public.support_tickets ALTER COLUMN ticket_number SET NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS support_tickets_ticket_number_key ON public.support_tickets (ticket_number);

-- El número lo pone la base de datos y no cambia nunca.
CREATE OR REPLACE FUNCTION public.support_tickets_protect_number()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
    IF TG_OP = 'INSERT' THEN
        NEW.ticket_number := nextval('public.support_ticket_number_seq');
    ELSIF NEW.ticket_number IS DISTINCT FROM OLD.ticket_number THEN
        RAISE EXCEPTION 'El número de un ticket no se puede cambiar' USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.support_tickets_protect_number() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS support_tickets_protect_number ON public.support_tickets;
CREATE TRIGGER support_tickets_protect_number
    BEFORE INSERT OR UPDATE OF ticket_number ON public.support_tickets
    FOR EACH ROW EXECUTE FUNCTION public.support_tickets_protect_number();

COMMIT;
