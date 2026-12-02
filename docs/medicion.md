# Medición de www.modira.es

Código: `src/lib/analytics.ts` (envío), `src/lib/consent.ts` (consentimiento), `src/lib/boot.ts` (Consent Mode por defecto).

## Reglas

1. **Sin consentimiento no se mide nada.** Consent Mode v2 arranca en `denied` (script de arranque). `gtag.js` solo se descarga después de aceptar la analítica, y solo en `www.modira.es` / `modira.es`. Para probar en local se usa `?ga_debug=1`.
2. **Propiedad GA4 existente**: `G-P3ENCKHRFL` (propiedad 553700072). No se ha creado ninguna propiedad nueva.
3. **Sin datos personales en GA4.** `track()` descarta las claves que parecen datos personales (email, nombre, teléfono, mensaje…) y recorta cada valor a 100 caracteres. Nunca se envía el texto del formulario ni el de la conversación con la IA.
4. **Tráfico interno.** Visitar cualquier URL con `?modira_internal=1` marca el navegador, que envía `traffic_type=internal`. Con `?modira_internal=0` se desmarca. Para excluirlo hay que activar el filtro *Internal traffic* en GA4.
5. **Supabase como complemento, no duplicado.** Solo los eventos clave (`KEY_EVENTS`) se envían además a la Edge Function `web-tracking`, que los guarda en `marketing_attribution_events` con sus UTM. La función rechaza el evento si no hay consentimiento (`202 consent_required`).

## Catálogo de eventos

| Evento | Cuándo | Parámetros | ¿Supabase? |
|---|---|---|---|
| `generate_lead` | El RPC `submit_audit_request` confirma la solicitud | `form_id`, `form_location`, `company_size`, `sector` | Sí |
| `form_start` | Primera interacción con el formulario | `form_id` | Sí |
| `form_abandon` | Sale de la página con el formulario empezado y sin enviar | `form_id` | Sí |
| `form_error` | Error de validación o del servidor | `form_id`, `error_type`, `error_field`, `form_location` | No |
| `cta_click` | Clic en un CTA (`data-track="cta_click"`) | `cta_id`, `cta_location` | No |
| `plan_select` | Elige un plan Modira Care | `plan`, `location` | Sí |
| `scope_select` | Cambia el alcance técnico en /precios | `scope` | No |
| `service_click` / `sector_click` | Clic en una tarjeta de servicio o de sector | `service` / `sector`, `location` | No |
| `nav_click` | Navegación principal | destino | No |
| `client_area_click` | Clic en "Área de clientes" | `location` | Sí |
| `contact_click` | mailto, tel, WhatsApp, LinkedIn o Instagram (automático) | `method` | Sí |
| `faq_open` | Abre una pregunta frecuente | `question_id` | No |
| `layer_select` | Cambia la capa en el flujo Reglas/IA/Persona | `layer` | No |
| `calculator_complete` | Usa la calculadora (una vez por visita) | `hours_month_bucket` | Sí |
| `ai_chat_open` | Abre Modira AI | `location` | No |
| `ai_chat_start` | Primer mensaje de la conversación | `via` | Sí |
| `ai_message_sent` | Cada mensaje (sin contenido) | `turn`, `via` | No |
| `ai_suggestion_click` | Pregunta sugerida | `suggestion` (texto fijo de la web) | No |
| `ai_chat_lead_cta` | CTA de diagnóstico dentro del chat | `cta_location` | Sí |
| `ai_chat_error` | Error del asistente | `status` | No |
| `ai_chat_reset` | Nueva conversación | — | No |
| `theme_change` | Cambia claro/oscuro | `theme` | No |
| `cookie_consent` | Decide sobre cookies (solo llega si acepta) | `analytics` | No |
| `page_not_found` | Se muestra la 404 | `path` | No |

## Configuración pendiente en GA4 (propiedad 553700072)

- Marcar `generate_lead` como evento clave. Hoy solo lo son `purchase`, `qualify_lead` y `close_convert_lead`.
- Activar el filtro de datos *Internal traffic*: probarlo primero y después pasarlo a *Activo*.
- Opcional: registrar como dimensiones personalizadas `form_location`, `cta_id`, `plan` y `service`.
