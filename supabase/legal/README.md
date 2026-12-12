# Documentos legales de MODIRA

La fuente de verdad es la tabla `public.legal_documents` de Supabase. Estos `.md` son la copia de trabajo de las versiones vigentes. La migración `251_legal_corpus_v3.sql` publicó la 3.0 de los once documentos y la `252_legal_corpus_v31.sql` la 3.1 de siete (aviso legal, privacidad, términos de uso, contratación de proyectos y hosting, condiciones generales y particulares de Modira Care y DPA); cookies, uso de IA y privacidad del personal siguen en 3.0. Después, la 258 y la 267 publicaron otras versiones, la 281 la privacidad 3.3 y la `282b_legal_audit_terms_32.sql` las condiciones del diagnóstico 3.2 (diagnóstico por escrito, respuesta en menos de 24 horas) y la `283b_legal_diagnostico_herramientas.sql` las condiciones del diagnóstico 3.3 y la privacidad 3.4 (herramientas opcionales en el formulario; el sector se guarda con la solicitud). Las versiones anteriores quedan cerradas en la tabla como evidencia.

Cada bloque de 251 y 252 comprueba que el texto coincide con la huella SHA-256 de su `.md` con saltos LF (`.gitattributes` fija LF en estos archivos y en las migraciones). Si cambias un `.md`, publica una versión nueva: no edites una migración aplicada.

Desde la migración 230, `publish_legal_document_version` rechaza textos vacíos, demasiado cortos o con marcas de prueba o de plantilla, y `legal_acceptances` solo admite la versión vigente con su hash exacto.

## Cómo se ve en la web
- `www.modira.es/legal/<slug>` (`src/pages/legal/[doc].astro`) pinta la versión vigente en el build y la vuelve a leer en cada visita (`src/lib/legalLive.ts`). Si la huella cambió, muestra la nueva sin redesplegar.
- El registro, el diagnóstico, los presupuestos y el mantenimiento registran en `legal_acceptances` la versión vigente y su hash. Lo que se ve es lo que se acepta.

| Tipo | Página |
|---|---|
| legal_notice | /legal/aviso-legal |
| privacy_information | /legal/privacidad |
| cookie_policy | /legal/cookies |
| terms_of_use | /legal/terminos |
| contract_terms | /legal/condiciones-contratacion (proyectos y hosting) |
| maintenance_contract_terms | /legal/mantenimiento |
| maintenance_specific_conditions | /legal/mantenimiento-planes |
| data_processing_agreement | /legal/encargo-tratamiento |
| audit_terms | /legal/condiciones-auditoria |
| ai_usage | /legal/uso-de-ia |
| worker_privacy_information | /legal/privacidad-personal (la acepta cada trabajador al activar su cuenta) |

## Cómo cambiar un texto (SQL editor de Supabase)
Las filas son inmutables: cada cambio es una versión nueva y la anterior queda cerrada como evidencia de lo que otros aceptaron.

```sql
SELECT public.publish_legal_document_version(
  'privacy_information',          -- tipo
  '2.1',                          -- versión nueva (no puede repetirse)
  'Información de privacidad',    -- título (se usa como <h1>)
  $t$# Información de privacidad

## 1. Quién trata tus datos
Texto...
- elemento de lista
| Columna | Columna |
| valor | valor |
$t$
);
```

Formato: `## ` sección, `### ` subsección, `- ` lista y `| a | b |` tabla (la primera fila es la cabecera). Una línea en blanco separa bloques.

## Ojo al cambiar
- **Cookies:** si cambian las finalidades, sube también `COOKIE_POLICY_VERSION` (`src/lib/config.ts`) y `v_policy_version` de `record_cookie_consent`, para volver a preguntar.
- **Cuentas y contratos existentes:** el portal y el CRM no vuelven a pedir la aceptación a cuentas activas. Cada texto dice desde cuándo se aplica a quien aceptó la versión anterior, y hay que avisarles por correo.
- **Contratos en vigor:** cada aceptación queda ligada a la versión que se aceptó. Para aplicar cambios a contratos vigentes, las condiciones exigen un preaviso (30 días en mantenimiento, 15 días en términos de uso y en subencargados del DPA).
- **Revisión legal:** antes de usar los textos con clientes reales, deben revisarlos un abogado colegiado.
