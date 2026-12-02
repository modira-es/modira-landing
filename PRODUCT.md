# Product

<!-- impeccable:product-schema 1 -->

## Platform

web

## Users

- **Primary:** owners, managers and operations/commercial leads of Spanish SMEs (pymes) who lose time on repetitive manual work (copying data between tools, chasing leads, invoicing, follow-ups) and are evaluating whether to automate. They arrive from search, social (Instagram, LinkedIn) or referral, usually on mobile first and desktop when they evaluate seriously.
- **Secondary:** existing Modira clients who need the client-area login (`/auth`, portal lives in `modira-client`).

## Product Purpose

Modira's public website. It explains what Modira does, for whom and how, and turns qualified visitors into requests for the **free audit** (`submit_audit_request` → `audit_requests` → CRM lead in `marketing_leads`). Success means more qualified audit requests and contacts, all measured in GA4 and visible in the employee CRM.

## Positioning

Modira designs, implements **and maintains** business automations, AI applied to processes and lead-capture websites as one ecosystem, and stays responsible for it afterwards through Modira Care. Pricing for maintenance is set by both the service level **and the technical complexity of the covered ecosystem**. Projects are quoted as a closed budget with payments tied to real milestones.

## Operating Context

- Free audit first: an initial analysis of a process, with conditions in `/condiciones-auditoria-gratuita` (legal document `audit_terms`, versioned in Supabase).
- Implementation: custom quote → acceptance fixes scope, total, milestones and payment schedule → build → tests → delivery → initial implementation warranty (defects from the original implementation fixed without using maintenance hours).
- Maintenance (Modira Care): monthly contract that lists the covered solutions, projects and automations explicitly.
- Tools that appear in the work: Make, Zapier, n8n, CRMs, email, webhooks, APIs, databases, Supabase/PostgreSQL, Stripe, AI.

## Capabilities and Constraints

- Service lines with their own page (confirmed 2026-11-30): **automatización de procesos**, **IA aplicada a procesos**, **desarrollo web**. Custom applications are not a separate service page (they appear only as scope that Business maintenance can cover).
- Modira Care plans (confirmed; DB `maintenance_plans` matches): Essential 149 €/mes, up to 3 h, alcance básico; Growth 299 €/mes, up to 6 h, alcance estándar; Business 499 €/mes, up to 12 h, alcance avanzado; Custom, price on request. Shown **IVA incluido**. Unused hours do not roll over. New automations, integrations, apps, modules, redesigns and migrations are outside maintenance and quoted separately.
- Do **not** publish implementation prices, internal payment categories (50/50, 40/30/30…), or the internal extra-hour rate.
- Stack: React 19, Vite 7, Tailwind 4, Wouter, Supabase (shared project with `modira-client` and `modira-employee`), GA4 behind cookie consent.
- Legal texts (privacy, cookies, terms) are versioned in Supabase `legal_documents` with acceptance records; they must stay database-driven.

## Brand Commitments

- Identity in `../identidad visual Modira/`: Archivo for UI, Highway Gothic Plus 30 only in the MODIRA wordmark, navy `#06214B`, primary `#0B45A0`, accent `#2E7CF6` (never as text), neutrals tinted 213–220°. Symbol: a monoline stroke (1/10 of the side) that flows down into a solid dome; it is never distorted, rotated, recoloured semantically or boxed.
- Voice: Spanish (Spain), tú, clear, concrete, no hype, no unfounded claims.
- Contact: info@modira.es, Instagram https://www.instagram.com/modira.es/, LinkedIn https://www.linkedin.com/company/modira/. No phone.

## Evidence on Hand

- Commercial sources: `Mantenimientos.txt`, `Guía explicativa del sistema de pagos (servicios) de MODIRA.txt`.
- Logos: `client/public/Images/logo-modira-azul.png`, `logo-modira-blanco.png`; wordmark font `client/public/Fonts/Highwaygothicplus30-Modira.otf`.
- **No** testimonials, client logos, case studies, metrics of results or certifications exist. Do not fabricate any (no "+X clientes", no "ahorra X horas").

## Product Principles

1. Truth over persuasion: every claim must trace to the commercial sources or the user's answers.
2. The audit is the front door: every page leads to one low-risk next step.
3. Explain the mechanism (how Modira works, what is included and what is not) instead of promising outcomes.
4. Responsibility after delivery is the differentiator: maintenance, warranty and explicit scope.

## Accessibility & Inclusion

WCAG 2.2 AA minimum, keyboard-complete forms, visible focus, `prefers-reduced-motion` respected for all motion.
