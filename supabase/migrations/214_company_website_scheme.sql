-- 214 · Web de empresa: se admite sin esquema (www.empresa.com), pero si
-- lleva esquema solo puede ser http o https. Rechaza javascript:, data:,
-- vbscript:, file:, etc. (revisión automática tras la 211).
BEGIN;
ALTER TABLE public.companies DROP CONSTRAINT IF EXISTS companies_website_scheme;
ALTER TABLE public.companies ADD CONSTRAINT companies_website_scheme CHECK (
    website IS NULL
    OR website = ''
    OR (website ~* '^https?://[^\s]+$')
    OR (website !~* '^[a-z][a-z0-9+.\-]*:' AND website !~ '\s' AND website !~ '^//')
) NOT VALID;
ALTER TABLE public.companies VALIDATE CONSTRAINT companies_website_scheme;
COMMIT;
