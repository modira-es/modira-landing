# Modira Landing

Landing pública y superficie comercial de Modira.

## Objetivo

Presenta la propuesta de valor de Modira, sus servicios, guías y contenidos legales. También contiene la entrada pública de autenticación, consentimiento de cookies y las integraciones de captación, IA y checkout que corresponden a la web pública.

## Stack

- React 19 + TypeScript.
- Vite + esbuild.
- Wouter.
- Tailwind CSS 4 y componentes Radix/shadcn.
- Supabase Auth, PostgreSQL, RLS, RPC y Edge Functions.
- Express + tRPC auxiliar.
- Stripe para checkout y operaciones de pago.
- Vitest.

## Desarrollo

Ejecutar desde esta carpeta:

```powershell
npm install
npm run dev
npm run check
npm run build
npm run start
npm test
npm run format
```

El script `db:push` solo informa de que las migraciones se gestionan mediante Supabase; no ejecutar Drizzle antiguo.

## Rutas activas

El router está en `client/src/App.tsx`.

| Ruta | Componente |
|---|---|
| `/` | `client/src/pages/Home.tsx` |
| `/auth` | `client/src/pages/Auth.tsx` |
| `/como-trabajamos` | `client/src/pages/HowWeWorkGuide.tsx` |
| `/servicios` | `client/src/pages/ServicesGuide.tsx` |
| `/quienes-somos` | `client/src/pages/WhoWeAre.tsx` |
| `/guia-usuario` | `client/src/pages/UserGuide.tsx` |
| `/condiciones-auditoria-gratuita` | `client/src/pages/AuditConditions.tsx` |
| `/politica-privacidad` | `client/src/pages/PrivacyPolicy.tsx` |
| `/politica-cookies` | `client/src/pages/CookiePolicy.tsx` |
| `/terminos` | `client/src/pages/TermsOfService.tsx` |
| `/aviso-legal` | `client/src/pages/LegalNotice.tsx` |
| `/404` y fallback | `client/src/pages/NotFound.tsx` |

Las rutas del área privada de cliente están comentadas en esta aplicación. El portal privado activo se encuentra en `modira-client`; no duplicar ni reactivar sus rutas aquí sin una decisión de arquitectura.

## Frontend principal

```text
client/src/App.tsx
client/src/main.tsx
client/src/pages/Home.tsx
client/src/pages/Auth.tsx
client/src/pages/HowWeWorkGuide.tsx
client/src/pages/ServicesGuide.tsx
client/src/pages/WhoWeAre.tsx
client/src/pages/UserGuide.tsx
client/src/pages/AuditConditions.tsx
client/src/pages/PrivacyPolicy.tsx
client/src/pages/CookiePolicy.tsx
client/src/pages/TermsOfService.tsx
client/src/pages/LegalNotice.tsx
client/src/components/Header.tsx
client/src/components/HowWeWork.tsx
client/src/components/AIChatBot.tsx
client/src/components/AIChatBox.tsx
client/src/components/CookieBanner.tsx
client/src/components/LegalDocumentContent.tsx
client/src/contexts/AuthContext.tsx
client/src/contexts/ThemeContext.tsx
client/src/lib/supabase.ts
client/src/lib/legalDocuments.ts
client/src/index.css
client/src/components/ui/
client/public/Images/
client/public/Fonts/
```

`Home.tsx` contiene la composición comercial, el diagrama de integraciones y llamadas de Supabase asociadas a formularios o captación. Para cambiar textos, CTAs o formularios, revisar también Header, chat, cookies, legales y `lib/legalDocuments.ts`.

## Autenticación pública

La autenticación está en `client/src/contexts/AuthContext.tsx` y usa Supabase Auth. No asumir tablas locales, endpoints tRPC de login ni el flujo de autenticación descrito en documentación antigua.

Antes de cambiar registro, login, recuperación, email de confirmación o captcha, revisar:

```text
client/src/App.tsx
client/src/pages/Auth.tsx
client/src/contexts/AuthContext.tsx
client/src/lib/supabase.ts
supabase/config.toml
```

## Supabase y Edge Functions

```text
supabase/config.toml
supabase/functions/deno.json
supabase/functions/create-checkout-session/index.ts
supabase/functions/generate-project-scope-document/index.ts
supabase/functions/get-stripe-payment-receipt/index.ts
supabase/functions/maintenance-stripe/index.ts
supabase/functions/modira-ai/index.ts
supabase/functions/process-account-deletion/index.ts
supabase/functions/set-invoice-document-hash/index.ts
supabase/functions/set-quotation-document-hash/index.ts
supabase/functions/stripe-webhook/index.ts
supabase/migrations/
```

La configuración Supabase vigente define:

- JWT obligatorio para las funciones autenticadas.
- Webhook de Stripe sin JWT de usuario, validado por firma HMAC.
- URL principal `https://modira.es` y redirects de producción.
- Confirmación de email.
- Cloudflare Turnstile mediante secreto de entorno.
- Rotación de refresh tokens y límites de solicitudes de auth.

Las migraciones incluyen esquema base, auth/RLS, clientes, proyectos, presupuestos, documentos, facturación, mantenimiento, IA, RBAC, gastos, tareas, nóminas, notificaciones, marketing, consentimiento y declaración de edad.

## Legal y cookies

Los puntos principales son:

```text
client/src/components/CookieBanner.tsx
client/src/components/LegalDocumentContent.tsx
client/src/lib/legalDocuments.ts
client/src/pages/PrivacyPolicy.tsx
client/src/pages/CookiePolicy.tsx
client/src/pages/TermsOfService.tsx
client/src/pages/LegalNotice.tsx
```

Los cambios legales deben contrastarse con las migraciones de consentimiento y con el flujo de registro. No cambiar versiones, hashes o aceptación de documentos solo desde React.

## Servidor

```text
server/_core/index.ts
server/_core/context.ts
server/_core/env.ts
server/_core/trpc.ts
server/_core/systemRouter.ts
server/routers.ts
server/routers/admin.ts
server/routers/stripe.ts
server/lib/supabase.ts
shared/const.ts
shared/types.ts
```

## Seguridad y despliegue

- No incluir valores de `.env` en commits, documentación ni mensajes.
- No exponer secretos de Supabase, Stripe, Turnstile o backups.
- Mantener `stripe-webhook` protegido por firma HMAC.
- Mantener RLS y validación server-side aunque el frontend valide formularios.
- Revisar `vercel.json`, `vite.config.ts` y `supabase/config.toml` si cambia el despliegue.
- Ejecutar `npm run check` tras cambios TypeScript y `npm run build` tras cambios de rutas, assets o bundling.
