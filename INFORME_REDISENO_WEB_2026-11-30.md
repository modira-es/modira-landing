# Informe del rediseño de la web pública de Modira

Fecha: 30/11/2026 · Proyecto: `modira-landing-clean` · Estado: **implementado y probado en local; no publicado.**

Leyenda: **[I]** implementado · **[C]** comprobado con pruebas o mediciones · **[E]** necesita intervención externa (tuya o de un profesional).

---

## 1. Resumen

- Web pública rehecha desde cero: 11 páginas comerciales, 5 legales, agradecimiento, 404, acceso de clientes y guía. Usa la identidad de marca: Archivo, marino `#06214B`, primario `#0B45A0` y el símbolo redibujado en vector.
- La portada sigue la estructura que elegiste, «auditoría en portada»: el formulario real de la auditoría está en la primera pantalla y cada sección posterior responde a una objeción.
- Todas las páginas públicas se **prerenderizan a HTML estático**, con metadatos, canonical en `www` y JSON-LD propios. Lighthouse en móvil: **Accesibilidad 100, Buenas prácticas 100, SEO 100, Rendimiento 96-99** [C].
- 29 de 29 pruebas funcionales con Playwright superadas y 7 de 7 tests unitarios de SEO [C].
- **Antes de publicar, imprescindible:** aplicar la migración 205 y revisar los puntos de la sección 12.

## 2. Arquitectura final

| URL | Página | Indexable |
|---|---|---|
| `/` | Inicio, con el formulario de auditoría en portada | Sí |
| `/servicios` | Hub de servicios | Sí |
| `/servicios/automatizacion-de-procesos` | Automatización de procesos | Sí |
| `/servicios/automatizacion-con-ia` | IA aplicada a procesos | Sí |
| `/servicios/diseno-web` | Diseño web para captar clientes | Sí |
| `/servicios/mantenimiento-y-soporte` | Modira Care: planes, alcance, incluido / no incluido, Custom | Sí |
| `/como-trabajamos` | Método, pagos por hitos, cambios de alcance, garantía | Sí |
| `/quienes-somos` | Quiénes somos | Sí |
| `/auditoria-gratuita` | Formulario completo y «qué pasa después» | Sí |
| `/auditoria-gratuita/gracias` | Agradecimiento | No (noindex) |
| `/contacto` | Email, redes, acceso clientes | Sí |
| `/aviso-legal`, `/politica-privacidad`, `/politica-cookies`, `/terminos`, `/condiciones-auditoria-gratuita` | Legales | Sí |
| `/auth` | Acceso clientes, sin cambios de lógica | No |
| `/guia-usuario` | Guía del área de clientes | No |
| cualquier otra | 404 personalizada, con código HTTP 404 real | No |

**Redirecciones 301** (`vercel.json`): `/mantenimiento`, `/servicios/desarrollo-web` y `/servicios/inteligencia-artificial` llevan a sus URLs nuevas [I].

**Blog:** no se ha creado. La investigación SEO lo recomienda en `/recursos` cuando exista capacidad para publicar 1-2 artículos al mes, y propone 5 temas (sección 6). No se han creado páginas artificiales.

**Decisiones sobre funcionalidades existentes:**
- **Chat IA (`AIChatBot`):** no está montado. La función `modira-ai` no responde a CORS para `www.modira.es`, así que hoy no funciona en producción [C], y su tratamiento de datos (envío a un proveedor de IA) requiere revisión legal. El componente se conserva.
- **Botón flotante de cookies:** retirado, porque tapaba el formulario en móvil. La retirada del consentimiento sigue disponible en «Configurar cookies» del pie de todas las páginas.
- **Páginas antiguas:** copia íntegra en `backups/landing-v1-2026-11-30/` (`src`, `public`, `index.html`, `vercel.json`, `package*.json`).

## 3. Sistema de diseño y componentes

- **Tokens** en `client/src/index.css`, tomados de `identidad visual Modira/01-BRAND`:
  - colores de marca, superficies, texto, semánticos y texto sobre marino;
  - radios de 4 a 12 px;
  - curvas de movimiento.
  Los primitives de `components/ui` siguen funcionando mediante alias.
- **Tipografía:** Archivo variable, autoalojada (sin conexión a Google Fonts) y precargada. Highway Gothic solo en el logotipo.
- **Símbolo:** vectorizado desde `logo-modira-azul.png`. Genera el favicon (SVG adaptable a modo oscuro), el ICO, los iconos PWA y la imagen Open Graph 1200×630. **[E] Si existe el SVG maestro del símbolo, conviene sustituir el trazado** (`site/components/Logo.tsx`, `SYMBOL_PATH`).
- **Componentes** (`client/src/site/components/`):

  | Componente | Función |
  |---|---|
  | `Logo` | Lockup con las proporciones del manual |
  | `Button` | `cva`: primary, secondary, light, ghost-light, link; estados hover, focus, active y loading |
  | `SiteHeader` | Desplegable de servicios accesible y menú móvil a pantalla completa con Escape |
  | `SiteFooter` | Navegación, redes y «Configurar cookies» |
  | `Layout` | Enlace de salto, foco al navegar, metadatos y revelado al hacer scroll |
  | `FlowField` | Trazos de flujo animados que se asientan en la cúpula |
  | `AuditForm` | Formulario de auditoría |
  | `Sections` | `PageHero`, `SectionHead`, `FlowChain`, `IntegrationDiagram`, `PlanCards`, `PlanMatrix`, `Faq`, `CtaBand` |
  | `Legal` | Páginas legales |

- **Revisión de diseño independiente (Impeccable, 3 rondas):**
  - Corregido:
    - banner de cookies reducido a una barra inferior que no tapa el formulario, con margen de foco (WCAG 2.4.11);
    - trazos del hero visibles sin cruzar texto, con variante móvil;
    - interacción de firma real: al enviar la auditoría, los trazos se asientan en la cúpula, que se llena de azul;
    - eliminada la entrada uniforme «oculto hasta hacer scroll»;
    - conectores visibles en el diagrama;
    - sin sombras en reposo;
    - sin CTA duplicado en móvil;
    - línea del método que termina en cúpula;
    - símbolo sin enmarcar.
  - **Contador retirado de precios y horas:** al animar mostraba precios intermedios falsos (por ejemplo 89 €). No hay métricas verificables que animar sin inventar datos, así que la web no tiene contadores.
  - Pendiente menor: en móvil, el título del paso 5 del método queda 16 px más a la derecha.
- **`DESIGN.md` y `.impeccable/design.json`:** sistema documentado a partir del código construido.
- **Herramientas usadas:**
  - **Impeccable:** registro de producto (`PRODUCT.md`), tirada de estructuras (elegiste la tuya), contrato de dirección, reglas de calidad, detector mecánico (0 hallazgos) y revisión final independiente.
  - **21st.dev:** búsqueda de componentes. Señaló los de Magic UI.
  - **Magic UI:** `animated-beam` en el diagrama de integraciones, cargado en diferido al acercarse a pantalla, sobre conectores estáticos. `number-ticker` se integró, pero se retiró tras la revisión (ver arriba).
- **Movimiento:**
  - trazos que se dibujan y pulsos de luz en la portada;
  - haces entre herramientas;
  - línea del método que se dibuja al hacer scroll;
  - cúpula que se asienta al enviar la auditoría;
  - flechas de botón.
  Todo se desactiva con `prefers-reduced-motion` [C].

## 4. Contenido y conversión

- **Fuentes de los textos:** `Mantenimientos.txt`, la guía de pagos, las condiciones de la auditoría y tus respuestas del 30/11. Todo está en `client/src/site/content.ts`, con la fuente citada.
- **Lo que no aparece:** testimonios, logos de clientes, métricas de resultados, precios de implantación y porcentajes internos de pago.
- **Recorrido de conversión:** el formulario está en la portada y CTA de auditoría en cabecera, cada servicio, Care y cierre de cada página. Los botones «Consultar el plan X» rellenan el formulario con el plan.
- **Objeciones tratadas:**
  - ¿aplica a mi empresa?
  - ¿qué hacéis exactamente?
  - ¿con mis herramientas?
  - ¿cuánto y cómo pago?
  - ¿y después de la entrega?
  - qué no prometemos;
  - preguntas frecuentes.

**Contradicciones detectadas en los documentos y cómo se han resuelto:**

1. `Mantenimientos.txt` pone 349 € (Growth) y 649 € (Business) en dos ejemplos. Se publican 149 / 299 / 499 €, que coinciden con la base de datos y con tu confirmación.
2. «Precios CON IVA»: se muestra «IVA incluido», como confirmaste.
3. La tabla «para la web» da a Growth «Asesoramiento técnico» y a Business «Revisión continua», pero las descripciones de los planes no lo dicen igual. Se ha seguido la tabla. **[E] Confírmalo.**
4. La web antigua publicaba planes con «Hasta 10 automatizaciones / ilimitadas» y precios «Desde». Se han retirado.

## 5. Formulario de auditoría y Supabase

**Flujo:** `submit_audit_request` → `audit_requests` → el trigger `marketing_capture_audit_request_lead` crea o actualiza el lead en `marketing_leads` y `marketing_lead_sources`, que es lo que ve el CRM. La aceptación de privacidad y de condiciones queda en `legal_acceptances`, con hash del documento vigente. No se han creado tablas nuevas.

**Campos y casillas:**
- Campos mínimos: nombre, email, empresa, número de empleados y proceso.
- Casillas:
  - obligatoria «He leído la información sobre protección de datos» (acuse de recibo, no consentimiento);
  - obligatoria de aceptación de las condiciones;
  - **opcional y desmarcada** para comunicaciones comerciales.

**Validaciones y antispam:**
- Validación por campo con mensajes claros y foco en el primer error.
- Doble envío bloqueado [C].
- Error de límite con un mensaje comprensible [C].
- Antispam:
  - límite en BD de 3 solicitudes por hora e identidad, más un límite global;
  - campo trampa;
  - tiempo mínimo de cumplimentación.

**Migración `supabase/migrations/205_audit_request_marketing_consent.sql`** [I]: crea una sobrecarga aditiva de `submit_audit_request` con `p_marketing_consent`. Reutiliza la función existente, sin modificarla:
- marca `marketing_leads.marketing_consent_status` (`granted` o `denied`);
- registra la evidencia en `legal_acceptances` (`consented`, `commercial_communications`).

> **[E] NO está aplicada en la base de datos.** El nuevo formulario la necesita, así que hay que aplicarla antes de publicar. Puedo hacerlo yo si me autorizas.

**Funciones que no se han tocado:** `web-tracking` y su captura de leads, que requiere el secreto de Turnstile.

**Página de condiciones de auditoría:** ahora muestra el texto vigente en `legal_documents.audit_terms`, que es el que se acepta y cuyo hash se registra. Antes mostraba un texto escrito a mano diferente.

## 6. SEO

**Técnico** [I][C]:
- HTML prerenderizado por ruta.
- `title` y `meta description` únicos, verificados por test.
- Canonical absoluto en `https://www.modira.es`. Antes apuntaba a `modira.es`, que redirige a `www`.
- `robots` por página y `robots.txt` generado.
- `sitemap.xml` con solo las 15 URLs indexables.
- Open Graph y Twitter Cards con imagen propia.
- Favicon e iconos.
- Un H1 por página y jerarquía semántica.
- Breadcrumbs visibles y en JSON-LD.
- 404 con estado real.
- URLs limpias.
- Enlazado interno con anchors descriptivos.

**JSON-LD** en `@graph`:
- `ProfessionalService` (organización: localidad, sin calle; `sameAs` a Instagram y LinkedIn);
- `WebSite` y `WebPage`;
- `BreadcrumbList`;
- `Service` por servicio;
- `OfferCatalog` de Care con precios y `valueAddedTaxIncluded: true`;
- `FAQPage`, `AboutPage` y `ContactPage`.

**Estratégico** (`seo-keywords.md`, 15 SERP analizadas el 30/11):
- Una keyword principal por página, sin canibalización.
- URLs adaptadas a la intención de búsqueda: `diseno-web`, `automatizacion-con-ia`, `mantenimiento-y-soporte`.
- **SEO local:**
  - prioridad media-baja;
  - perfil de Google Business solo si atiendes en persona;
  - perfiles en Clutch, Malt y Sortlist.
- **Blog en `/recursos`, cuando haya capacidad.** Temas propuestos:
  1. Qué procesos automatizar primero.
  2. Make vs Zapier vs n8n.
  3. Cuánto cuesta automatizar en España.
  4. Extraer datos de facturas con IA.
  5. Por qué fallan las automatizaciones.

**GEO / buscadores de IA:**
- `llms.txt` con descripción factual, servicios, precios de Care y enlaces. Es opcional y no afecta a la indexación.
- Entidad coherente en schema, pie y aviso legal.
- Respuestas directas en las preguntas frecuentes.

**No comprobable desde aquí** [E]: indexación real, posiciones y Search Console. Hace falta enviar el sitemap en Search Console tras publicar.

## 7. Analítica (GA4) y CRM

**Consentimiento:** se mantiene el ID `VITE_GA_MEASUREMENT_ID` y Consent Mode v2 denegado por defecto. GA4 solo se carga tras aceptar y con una sola etiqueta [C]. No se envía ningún evento sin consentimiento y no se encolan eventos previos.

**Eventos nuevos (nombres en snake_case):**

| Evento | Cuándo |
|---|---|
| `generate_lead` | Conversión; una vez por envío y no se repite al recargar [C] |
| `audit_form_start` | Primera interacción con el formulario |
| `audit_form_error` | Error de validación o de envío |
| `cta_click` | Clic en llamada a la acción |
| `contact_click` | Clic en el email de contacto |
| `social_click` | Clic en redes sociales |
| `client_access_click` | Clic en «Acceso clientes» |
| `plan_interest` | Interés en un plan de Care |
| `faq_open` | Apertura de una pregunta frecuente |

Las páginas vistas las registra GA4, sin `page_view` manual para no duplicar.

**CRM (`modira-employee`):** sin cambios necesarios. `ga4-sync` ya agrega todos los `eventName`, fuentes, canales, landing pages, dispositivos y países por rol con RLS. Además sincroniza los eventos clave desde la API Admin.

**[E] Marcar `generate_lead` como evento clave en GA4** (Administrar → Eventos clave). Hoy solo existen `close_convert_lead`, `qualify_lead` y `purchase` [C]. Con eso aparecerá como conversión y tasa de conversión en el CRM.

Usuarios, sesiones, fuentes y medios, canales, landing pages, tiempo de interacción, dispositivo y país ya los recoge GA4 por defecto.

## 8. Cookies y cumplimiento legal

**Banner auditado y corregido** [I][C]:
- enlace a la Política de cookies en la primera capa;
- Aceptar y Rechazar con el mismo estilo;
- configuración granular en un panel accesible;
- caducidad a los 24 meses;
- borrado de las cookies `_ga` al retirar el consentimiento;
- decisión registrada con `record_cookie_consent`;
- sin muro de cookies.

**Informe legal completo:** `informe-legal.md`, en la carpeta temporal de la sesión; los puntos clave se resumen aquí. Se ha contrastado con BOE (LSSI-CE, LOPDGDD), EUR-Lex (RGPD, Decisión DPF) y la Guía de cookies de la AEPD 2023. No constituye una certificación jurídica.

**Críticos [E]:**
- `maintenance_contract_terms` v1.1 («ESCRIBE AQUÍ EL TEXTO…») y `maintenance_specific_conditions` (documento de PRUEBA) figuran como **vigentes** en `legal_documents` mientras se venden los planes.

**Mayores [E]:** requieren editar documentos versionados con hash, así que no los he modificado.
- La Política de privacidad empieza en el apartado 2; el apartado «1. Responsable» aparece al final.
- Falta un salto de línea en «info@modira.esTitular».
- La Política de cookies da `info@modira.com` en lugar de `info@modira.es`.
- No hay una tabla de transferencias internacionales por proveedor.
- La lista de proveedores no coincide con el stack real (CRM, SMTP).
- La base jurídica de las comunicaciones comerciales es ambigua.
- No se listan cookies o almacenamiento de Turnstile, la sesión de Supabase Auth ni `modira_ai_session_id`.

**Resuelto en código:**
- Fuentes autoalojadas: ya no hay conexión a Google antes del consentimiento.
- Identificación del titular al inicio del aviso legal (LSSI art. 10).
- IVA indicado en todos los precios (LSSI art. 10.1.f).

**Datos que debes aportar [E]:**
- proveedor de CRM y de SMTP;
- certificación DPF de cada proveedor;
- región de Vercel;
- plazo de conservación de los leads;
- marca registrada, si la hay.

**Para un abogado [E]:**
- aplicación del art. 21.2 LSSI;
- roles de Stripe, GA4 y el proveedor de IA;
- riesgo del DPF;
- condiciones de mantenimiento;
- art. 50 del Reglamento de IA si se reactiva el chat.

## 9. Seguridad

**Cabeceras** (`vercel.json`) [I]:
- CSP restrictiva: `self`, Supabase, GA4, Turnstile; `frame-ancestors 'none'`; `object-src 'none'`;
- HSTS con preload;
- `X-Content-Type-Options`;
- `X-Frame-Options`;
- `Referrer-Policy`;
- `Permissions-Policy`;
- COOP.

**Comprobado** [C]:
- Sin secretos en el build: ni la clave de Stripe, ni `DATABASE_URL`, ni `service_role`. Solo se expone la clave anon/publicable, como antes.
- Escrituras solo a través de RPC `SECURITY DEFINER` con validación y límites; sin inserción directa.
- XSS: React escapa el contenido; los textos legales se renderizan como texto, sin HTML, y el JSON incrustado se escapa.
- SQL: sin SQL en el cliente.
- CSRF: no aplica, porque no hay cookies de sesión en la web pública.
- Dependencias: de 14 vulnerabilidades a **6 bajas**. Corregidas las críticas, altas y moderadas con `npm audit fix` y el override `qs@6.17.1`. Las 6 restantes están en `streamdown`, que solo usa el chat, y exigen un cambio mayor de versión.

**Cloudflare** (solo lectura) [C]: `modira.es` no está en Cloudflare, porque el DNS y el hosting están en Vercel. El widget de Turnstile «Modira Registro» cubre `www.modira.es`. No se ha modificado nada.

**Recomendaciones [E]:**
- Añadir Turnstile al formulario de auditoría. Requiere una Edge Function que verifique el token y el secreto `TURNSTILE_SECRET_KEY`.
- Rate limiting en el borde (WAF de Vercel).

## 10. Accesibilidad (WCAG 2.2 AA)

- Lighthouse Accesibilidad 100 en las páginas medidas [C].
- Teclado:
  - enlace «Saltar al contenido»;
  - foco visible de 3:1 (`#2E7CF6`);
  - foco al contenido al navegar.
- Menú y desplegable con `aria-expanded` y cierre con Escape; el panel de cookies con `role="dialog"`, ciclo de foco y Escape [C].
- Formularios:
  - etiquetas asociadas;
  - `aria-invalid` y `aria-describedby`;
  - errores con icono y texto, no solo color;
  - `autocomplete`;
  - controles de al menos 44 px.
- Zoom habilitado: se ha eliminado `maximum-scale=1`.
- Contraste según los tokens medidos del manual.
- `scroll-padding-top` para que la cabecera fija no tape el foco (2.4.11).
- Movimiento reducido respetado.

## 11. Rendimiento y responsive

**Lighthouse móvil**, servidor estático con compresión equivalente a Vercel:

| Página | Rendimiento | LCP | TBT | CLS |
|---|---|---|---|---|
| Inicio | 99 | 2,0 s | 30 ms | 0 |
| Mantenimiento | 99 | 2,0 s | 20 ms | 0 |
| Auditoría | 96 | 2,2 s | 70 ms | 0 |
| Automatización | 97 | 2,2 s | 40 ms | 0 |
| Privacidad | 96 | 2,3 s | 20 ms | 0 |

Accesibilidad, Buenas prácticas y SEO: 100 en todas. Son mediciones de laboratorio; las reales (CrUX) solo existirán tras publicar.

**Optimizaciones:**
- JavaScript inicial de 237 kB a 116 kB gzip.
- Supabase JS, `motion`, la página de acceso y la guía, en chunks diferidos.
- Precarga de la fuente.
- Fotografías antiguas sin licencia acreditada retiradas de `public/`.

**Responsive** [C]:
- Sin desbordamiento horizontal a 390 px en ninguna página.
- Menú móvil propio.
- Formulario a una columna.
- Tablas con scroll indicado.
- Tipografía fluida con `clamp()`.

## 12. Pendiente antes de publicar [E]

1. **Aplicar la migración 205** en Supabase. Si no se aplica, el formulario devolverá error.
2. Sustituir o retirar las condiciones de mantenimiento de prueba en `legal_documents`.
3. Corregir en `legal_documents` los errores de privacidad y cookies (sección 8), con nueva versión y hash.
4. Marcar `generate_lead` como evento clave en GA4.
5. Revisar el despliegue de Vercel:
   - comando de build `npm run build` y directorio de salida `dist/public`;
   - las variables `VITE_*` deben estar en Vercel, porque el prerender lee los documentos legales con la clave pública.
6. Tras publicar:
   - enviar el sitemap en Search Console;
   - validar los datos estructurados con la prueba de resultados enriquecidos;
   - comprobar las cabeceras y que la CSP no bloquee nada en producción.
7. Opcional:
   - SVG maestro del símbolo;
   - Turnstile en el formulario;
   - corregir el CORS de `modira-ai` antes de reactivar el chat;
   - rediseño de la composición de `/guia-usuario`, que solo ha recibido paleta y tipografía nuevas.

## 13. Archivos principales modificados o creados

- **Nuevos:**
  - `client/src/site/**` (contenido, SEO, analítica, componentes);
  - `client/src/pages/{Services,ServicePage,Maintenance,HowWeWork,About,AuditPage,AuditThanks,Contact,AuthRoute}.tsx`;
  - `client/src/entry-server.tsx`, `client/src/lib/publicApi.ts`;
  - `scripts/prerender.mjs`;
  - `client/public/{brand,og,llms.txt,site.webmanifest,favicon.ico}`;
  - `supabase/migrations/205_…sql`;
  - `PRODUCT.md`, `.impeccable/`;
  - `client/src/site/seo.test.ts`.
- **Reescritos:**
  - `App.tsx`, `main.tsx`, `index.css`, `index.html`;
  - `Home.tsx`, `NotFound.tsx`, páginas legales;
  - `CookieBanner.tsx`, `LegalDocumentContent.tsx`, `lib/legalDocuments.ts`;
  - `vercel.json`.
- **Ajustados:**
  - `Auth.tsx`: solo estilos;
  - `UserGuide.tsx`: paleta y tipografía;
  - `server/_core/vite.ts`: servir HTML prerenderizado y 404 real;
  - `package.json`: build y override `qs`;
  - `tsconfig.json`: `baseUrl`;
  - `vitest.config.ts`.
- **Eliminados** (con copia en `backups/`):
  - `ServicesGuide`, `HowWeWorkGuide`, `WhoWeAre`;
  - `components/Header`, `components/HowWeWork`;
  - fuentes Inter;
  - 3 fotografías.
- **Sin cambios:** `modira-client` y `modira-employee`.
