# modira-landing · www.modira.es

Web corporativa de MODIRA. Es un sitio **estático Astro 7**, con HTML real por ruta y sin framework de UI en el cliente, desplegado en **Vercel**.

> Repositorio GitHub `modira-es/modira-landing`: cada push a `main` despliega en Vercel. La web anterior (React + Vite + Express) sigue en el historial Git (commit `286f68c` y anteriores).

## Comandos

```bash
npm install
npm run dev         # http://localhost:3000 (el puerto 3000 está permitido por el CORS de modira-ai)
npm run check       # astro check (TypeScript)
npm test            # vitest: hash CSP, escape del chat, parser legal, precios
npm run build       # dist/ — lee los documentos legales vigentes de Supabase
npm run gen:vercel  # regenera vercel.json (redirecciones, cabeceras, CSP con hash)
npm run check:seo   # tras el build: JSON-LD, títulos, descripciones, h1 y canonical de dist/
```

Variables (en `.env` y en Vercel; todas públicas):
`PUBLIC_SUPABASE_URL`, `PUBLIC_SUPABASE_ANON_KEY`, `PUBLIC_GA_MEASUREMENT_ID`, `PUBLIC_SITE_URL` y, opcionalmente, `PUBLIC_CLIENT_PORTAL_URL` (por defecto `https://app.modira.es`). En el frontend no hay ninguna clave privada.

## Estructura

- `src/data/site.ts`: todo el texto comercial (servicios, sectores, planes, FAQ). Es la fuente de verdad del contenido.
  - `SITE.phone`: teléfono de contacto, vacío hasta que se publique. Al rellenarlo (por ejemplo `"+34 600 000 000"`), aparece solo en Contacto, en el pie, en `/legal/aviso-legal` (bajo el documento), en el JSON-LD (`telephone` de la organización y de su `contactPoint`) y en `llms.txt`. No hay que tocar nada más.
  - `SITE.sameAs`: perfiles públicos de la empresa (LinkedIn, Instagram…). Vacío, no se emite `sameAs` en el JSON-LD ni la columna «Síguenos» del pie; al añadir URLs aparecen en los dos sitios.
- `src/components/`: Header, Footer, CookieConsent, ModiraAI, AuditForm, CareCard (tarjeta 3D), LayersFlow, etc.
- `src/lib/`: `api` (fetch a Supabase), `consent`, `analytics`, `modiraAi`, `seo` (JSON-LD), `legalDocs`, `boot` (único script en línea).
- `src/pages/legal/*`: privacidad, cookies, términos y condiciones de la auditoría se leen de `legal_documents` en el build. Si la lectura falla, **el build falla**, a propósito.
- `docs/medicion.md`: catálogo de eventos GA4 y Supabase.

## Integraciones (reutilizadas, sin cambios en la base de datos)

| Función | Backend existente |
|---|---|
| Diagnóstico gratuito | RPC `submit_audit_request` → `audit_requests` + `legal_acceptances` + lead en `marketing_leads` (trigger) |
| Cookies | RPC `record_cookie_consent` → `cookie_consents` |
| Modira AI | Edge Function `modira-ai` → `ai_conversations` / `ai_messages` |
| Métricas clave | Edge Function `web-tracking` → `marketing_attribution_events` (solo con consentimiento) |
| Textos legales | `legal_documents` (versión vigente y hash) |

## Fechas de actualización y sitemap

`src/data/updated.ts` guarda la fecha del último cambio de contenido de cada página (los servicios y sectores la llevan en su campo `updated` de `site.ts`). De ahí salen el `lastmod` del sitemap y la línea «Actualizado: mes año». Al cambiar el texto de una página, actualiza su fecha.

## IndexNow (después de publicar)

La clave es pública por diseño y vive en `public/994dc7f6ae3101d9f8cac798fb6e3736.txt`. Cuando la web nueva esté en producción:

```bash
node scripts/indexnow.mjs --dry-run   # lista las URLs del sitemap publicado
node scripts/indexnow.mjs             # las envía a api.indexnow.org (Bing, Yandex, Seznam...)
```

El script se niega a enviar si la clave publicada no coincide. No forma parte del build.

## Si cambias el script de arranque

`src/lib/boot.ts` va en línea y la CSP lo autoriza por hash. Si lo cambias, ejecuta `npm run gen:vercel`: `npm test` falla si el hash no coincide.

## Supabase (proyecto compartido `ddjlsuceyqhhfhuiexat`)

`supabase/` es la carpeta canónica del proyecto Supabase que comparten la web, `modira-client` y `modira-employee`:

- `supabase/migrations/`: historial completo 001-214. Las 201-204 (analítica web) se crearon en `modira-employee` y están copiadas aquí para que el historial esté entero. La **205** (consentimiento comercial en la auditoría) **no está aplicada** en remoto; la web actual no la necesita.
- `supabase/functions/`: todas las Edge Functions desplegadas, incluidas `web-tracking` (la usa esta web) y `ga4-sync` (panel de empleados). `config.toml` fija `verify_jwt` de cada una igual que en producción.
- No reordenes, renombres ni borres migraciones aplicadas: añade una nueva posterior.
