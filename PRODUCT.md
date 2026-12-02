# Product

<!-- impeccable:product-schema 1 -->

## Platform

web

## Stack

Confirmado por el usuario (2 dic 2026): **React + Vite**, el mismo stack que las otras apps de Modira (React 19, TypeScript, Vite 7, Tailwind CSS 4, Wouter, Supabase). Modira-Web es la nueva web comercial y **sustituye a `modira-landing-clean`**. El portal privado sigue en `modira-client`; esta web solo enlaza a él («Área de clientes»).

Por decidir: qué funciones de `modira-landing-clean` pasan a la nueva web (auth pública, checkout de Stripe, chatbot `modira-ai`, banner de cookies) y cómo se resuelven SEO y prerender con una SPA de Vite.

## Users

- **Usuario principal:** gerente, propietario o responsable de operaciones o administración de una **pyme española de servicios de 5 a 100 empleados**, con la administración o el equipo comercial saturados. Tiene entre 35 y 60 años, no es técnico, usa WhatsApp, correo y Excel a diario y desconfía de «la IA». Valora ejemplos de su día a día, un precio claro y que alguien le responda.
- **Su objetivo en la web:** entender en pocos segundos qué hace MODIRA, si le sirve a su empresa y cuánto cuesta, y reservar un diagnóstico gratuito.
- **Sectores de lanzamiento:** (1) mantenimiento, instalaciones y servicios técnicos; (2) servicios profesionales (asesorías, despachos, ingenierías, consultoras). Fase 2: clínicas privadas y pymes B2B con equipo comercial. Fase 3: construcción y reformas, e industria pyme.
- **Audiencias secundarias:** empresas medianas (50 a 250 empleados) con varios sistemas desconectados; clientes actuales que entran al portal; asesorías y gestorías como partners (fase 2).

## Product Purpose

MODIRA es una empresa española de servicios de automatización para pymes. Implanta automatizaciones, con IA solo donde aporta, que conectan las herramientas de la empresa y quitan el trabajo repetitivo administrativo y comercial. Después las mantiene y las mejora.

La web es el principal canal de captación. Funciona bien cuando un visitante cualificado reserva el **diagnóstico gratuito** (videollamada de 30 a 45 minutos) o usa una conversión más ligera, como la calculadora de ahorro o el test de factura electrónica. KPI de referencia: conversión web a diagnóstico del 1 al 3 % del tráfico cualificado.

## Positioning

«Socio de operaciones automatizadas» para pymes; no una «agencia de IA» ni una «consultora de transformación digital».

> MODIRA implanta y mantiene automatizaciones con IA que conectan las herramientas de una pyme y eliminan el trabajo repetitivo administrativo y comercial. Con precio claro, resultados medidos y un portal donde el cliente ve, cada mes, qué funciona y cuánto tiempo ahorra.

Qué la diferencia, de más a menos fuerza:

1. Un portal de cliente propio (Modira Client) que muestra lo que hacen las automatizaciones.
2. Mantenimiento continuo y vigilancia proactiva («nos enteramos antes que tú»).
3. Retorno medido con un método publicado.
4. Precio claro.
5. Sin ataduras: los flujos, el código y la documentación son del cliente.
6. Especialización por sector.
7. Datos en Europa y una persona supervisando lo sensible.
8. Un solo interlocutor para web, CRM, automatizaciones y soporte.

Propuesta de valor de trabajo: «Tu empresa funciona sola en lo repetitivo. Tú decides en lo importante.» Claim de trabajo: «Automatización que se nota. Y que se mantiene.» Los dos son recomendaciones del documento 06 y no están confirmados como definitivos.

## Operating Context

- **Recorrido comercial:** SEO y GEO por servicio y sector → calculadora de ahorro o test de factura electrónica → diagnóstico gratuito → propuesta de una página → proyecto de arranque → plan de mantenimiento Modira Care → nuevas automatizaciones y referidos.
- **Ecosistema propio:** Modira Employee (backoffice interno, CRM y RBAC) y Modira Client (portal del cliente). Los formularios de la web deben llegar al CRM de MODIRA.
- **Herramientas que se presentan como estándar:** n8n, Make, APIs, WhatsApp, CRM, facturación, correo y hojas de cálculo. Las herramientas de terceros se contratan a nombre del cliente.
- **Contexto normativo útil como gancho, sin alarmismo:** factura electrónica B2B obligatoria desde el 6/10/2027 (empresas de más de 8 M€) y desde el 6/10/2028 (el resto); Verifactu, aplazado al 6/10/2028 (RDL 43/2026, pendiente de convalidación).
- **Cobro de proyectos:** pagos por hitos según la complejidad, la duración y el riesgo del proyecto. Las categorías son internas; el cliente solo ve su plan de pagos (ver `Guía explicativa del sistema de pagos (servicios) de MODIRA.txt`).

## Capabilities and Constraints

- **Idioma:** español de España, tratando de tú. Sin inglés innecesario.
- **Mapa del sitio objetivo** (brief 07, §2.1): inicio, hub y páginas de servicio, hub y páginas de sector, cómo trabajamos, precios, casos, recursos (calculadora, test de factura electrónica y artículos), sobre MODIRA, diagnóstico, contacto, partners (fase 2), área de clientes, páginas legales y `llms.txt`.
- **Requisitos:** Core Web Vitals en verde, HTML semántico, analítica que respete el RGPD con consentimiento previo, protección antispam sin captchas intrusivos, contenido editable sin programar (casos, artículos, sectores y precios), un asistente de IA que se identifique como tal y una página de política de uso de IA.
- **Fuentes autoalojadas** (RGPD: no cargar Google Fonts desde los servidores de Google).
- **Abierto:** qué funciones del portal Modira Client existen hoy, en concreto automatizaciones activas, ejecuciones, incidencias y horas ahorradas. Hay que confirmarlo con el equipo de producto antes de prometerlo; lo que no exista se marca como «próximamente».
- **Abierto:** el precio «desde» del proyecto de arranque no está fijado.
- **Abierto (contradicción que hay que resolver):** los documentos 06 y 07 hablan de «mantenimiento incluido», pero Modira Care es un plan mensual de pago. La web no debe decir «incluido» hasta que se decida qué significa.

## Brand Commitments

- **Nombre:** MODIRA (en mayúsculas en la marca). El plan de mantenimiento se llama **Modira Care**. El portal se presenta como «tu portal MODIRA».
- **Voz:** clara, cercana, directa y honesta; frases cortas, ejemplos reales de oficina y sin tecnicismos innecesarios. Sin superlativos («líderes», «los mejores», «revolucionario»).
- **Mensajes prohibidos:** «revolucionamos tu empresa con IA», «IA de última generación», «sustituye a tus empleados» o «reduce plantilla», «agentes autónomos que lo hacen todo», «transformación digital 360º», cifras sin método, «número 1» sin prueba de terceros, logos de herramientas presentados como clientes, plazos que no se puedan cumplir y subvenciones cerradas (Kit Digital, Kit Consulting) como si estuvieran disponibles.
- **La IA se explica como un reparto de papeles:** las reglas automáticas hacen lo que siempre es igual, la IA interpreta lo que cambia y una persona decide lo importante.
- **Identidad visual:** la carpeta `Identidad Visual Modira/` contiene la propuesta «Sistema Señal v1» (PDF, PNG y la maqueta `Home-html/Main.dc.html`). El usuario la ha confirmado como **solo una propuesta, no vinculante**. Sirve de referencia cuando se decida la dirección visual; no es una obligación. La dirección visual por defecto del brief 07 (§5) tiene el mismo estatus.

## Evidence on Hand

- **Precios confirmados por el usuario:** Modira Care Essential **149 €/mes** (hasta 3 h al mes, alcance básico), Growth **299 €/mes** (hasta 6 h, estándar) y Business **499 €/mes** (hasta 12 h, avanzado), todos con IVA. Custom con precio personalizado, presentado como «soluciones de mantenimiento personalizadas» y no como un cuarto plan. Fuente: `Mantenimientos.txt` (§1, §8–12). El diagnóstico es gratuito.
- **Investigación:** documentos 01 a 08 (sector, competencia, buenas prácticas web, público, modelos de negocio, estrategia, brief de diseño y fuentes), además de `Investigación de competencia.pdf` y `MEJORES PRÁCTICAS DISEÑO WEB.pdf`.
- **Lo que no existe y no se puede inventar:** clientes publicables, casos de éxito, testimonios, cifras medidas de horas ahorradas, fotos reales del equipo o de los clientes, certificaciones y reseñas. Se usan marcadores visibles (`[CASO PENDIENTE]`, `[TESTIMONIO PENDIENTE]`, `[CIFRA REAL PENDIENTE]`) y compromisos verificables («Precio cerrado antes de empezar», «Todo lo que construimos es tuyo»). Cualquier cifra de demostración en una maqueta se marca como ejemplo.

## Product Principles

1. **Honestidad antes que promesa.** Solo se muestra lo que es real; lo que falta se marca como pendiente. «Si no merece la pena automatizarlo, te lo decimos.»
2. **Se habla del trabajo que desaparece, no de la tecnología.** Los servicios se organizan por área de la empresa y por el dolor diario del sector.
3. **La transparencia es el producto.** Lo que pasa después de la entrega (mantenimiento, portal, alertas, propiedad del cliente) se cuenta igual de claro que la implantación.
4. **Hay una conversión principal.** Todo lleva al diagnóstico gratuito, con una alternativa más ligera (calculadora o caso) para quien aún no está listo.
5. **Precio claro desde el principio.** Precios «desde» visibles y costes de terceros separados.

## Accessibility & Inclusion

WCAG 2.2 AA como mínimo: navegación por teclado, foco visible, contraste de 4,5:1 en texto y 3:1 en elementos de interfaz, `lang="es"`, textos alternativos y etiquetas en los formularios. Se respeta `prefers-reduced-motion`. El banner de cookies tiene «Rechazar» tan visible como «Aceptar» (RGPD/AEPD) y no tapa el contenido principal. El público no es técnico, así que el lenguaje se mantiene llano.
