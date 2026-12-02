import { useEffect, useState, type ReactNode } from "react";
import { Link } from "wouter";
import LegalDocumentContent from "@/components/LegalDocumentContent";
import {
  getCurrentLegalDocument,
  type LegalDocument,
  type LegalDocumentType,
} from "@/lib/legalDocuments";
import { SITE } from "../content";
import { Breadcrumbs } from "./Blocks";

/*
 * Documentos legales versionados en Supabase (legal_documents).
 * El prerender inyecta la versión vigente en window.__MODIRA_LEGAL__ para que
 * el HTML estático contenga el texto (indexable y sin parpadeo). En el cliente
 * se vuelve a consultar Supabase y se muestra siempre la versión vigente.
 */

declare global {
  // eslint-disable-next-line no-var
  var __MODIRA_LEGAL__: Partial<Record<LegalDocumentType, LegalDocument>> | undefined;
}

const LEGAL_NAV = [
  { href: "/aviso-legal", label: "Aviso legal" },
  { href: "/politica-privacidad", label: "Política de privacidad" },
  { href: "/politica-cookies", label: "Política de cookies" },
  { href: "/terminos", label: "Términos y condiciones" },
  { href: "/condiciones-auditoria-gratuita", label: "Condiciones de la auditoría" },
];

export function LegalShell({
  title,
  meta,
  current,
  children,
}: {
  title: string;
  meta?: ReactNode;
  current: string;
  children: ReactNode;
}) {
  return (
    <section data-zone="" aria-labelledby="legal-title" className="relative pb-[var(--section-pad)] pt-[calc(72px+24px)] md:pt-[calc(72px+40px)]">
      <div className="container-l">
        <Breadcrumbs items={[{ name: "Inicio", path: "/" }, { name: title, path: current }]} />
        <div className="mt-8 grid grid-cols-[minmax(0,1fr)] gap-10 lg:grid-cols-[15rem_minmax(0,1fr)] lg:gap-16">
          <nav aria-label="Documentos legales" className="min-w-0 lg:sticky lg:top-28 lg:self-start">
            <ul className="flex gap-2 overflow-x-auto pb-2 lg:grid lg:gap-1 lg:overflow-visible lg:pb-0">
              {LEGAL_NAV.map((l) => {
                const active = l.href === current;
                return (
                  <li key={l.href} className="shrink-0">
                    <Link
                      href={l.href}
                      aria-current={active ? "page" : undefined}
                      className={
                        active
                          ? "t-body-sm flex min-h-11 items-center rounded-md border border-line-strong bg-glass-strong px-3 font-semibold text-fg"
                          : "t-body-sm flex min-h-11 items-center rounded-md border border-transparent px-3 text-fg-2 transition-colors duration-[120ms] hover:bg-glass-strong hover:text-fg"
                      }
                    >
                      {l.label}
                    </Link>
                  </li>
                );
              })}
            </ul>
          </nav>
          <article className="min-w-0">
            <h1 id="legal-title" className="t-section-xl text-fg">
              {title}
            </h1>
            {meta ? <div className="t-body-sm mt-3 text-fg-muted">{meta}</div> : null}
            <div className="legal-prose mt-10 max-w-[68ch] border-t border-line-subtle pt-10 [overflow-wrap:anywhere]">{children}</div>
          </article>
        </div>
      </div>
    </section>
  );
}

function formatDate(iso: string) {
  try {
    return new Intl.DateTimeFormat("es-ES", { dateStyle: "long" }).format(new Date(iso));
  } catch {
    return iso;
  }
}

export function LegalDocPage({
  type,
  title,
  path,
}: {
  type: LegalDocumentType;
  title: string;
  path: string;
}) {
  const initial = globalThis.__MODIRA_LEGAL__?.[type] ?? null;
  const [doc, setDoc] = useState<LegalDocument | null>(initial);
  const [error, setError] = useState(false);

  useEffect(() => {
    let alive = true;
    getCurrentLegalDocument(type)
      .then((d) => alive && setDoc(d))
      .catch(() => alive && !initial && setError(true));
    return () => {
      alive = false;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [type]);

  return (
    <LegalShell
      title={title}
      current={path}
      meta={
        doc ? (
          <>
            Versión {doc.version} · Vigente desde el {formatDate(doc.effective_from)}
          </>
        ) : null
      }
    >
      {doc ? (
        <LegalDocumentContent content={doc.content} />
      ) : error ? (
        <div role="alert" className="rounded-md border border-danger/40 bg-danger-soft p-4 text-fg">
          No hemos podido cargar este documento. Recarga la página o pídenoslo en{" "}
          <a href={`mailto:${SITE.email}`} className="link link-underlined font-semibold">
            {SITE.email}
          </a>
          .
        </div>
      ) : (
        <div aria-busy="true" aria-live="polite" className="space-y-3">
          <span className="sr-only">Cargando el documento…</span>
          {Array.from({ length: 8 }).map((_, i) => (
            <div key={i} className="h-4 animate-pulse rounded-sm bg-glass-strong" style={{ width: `${92 - (i % 3) * 14}%` }} />
          ))}
        </div>
      )}
    </LegalShell>
  );
}
