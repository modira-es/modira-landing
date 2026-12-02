import { LegalShell } from "@/site/components/Legal";
import { LEGAL_NOTICE_SECTIONS, type Block } from "@/site/legal/legalNoticeContent";

/*
 * Aviso legal. El texto jurídico no se ha modificado; solo el orden de
 * presentación: la identificación del titular (LSSI-CE art. 10) se muestra
 * primero para que sea accesible de forma directa.
 */

const ORDERED = [
  ...LEGAL_NOTICE_SECTIONS.filter((s) => s.id === "identificacion-del-titular"),
  ...LEGAL_NOTICE_SECTIONS.filter((s) => s.id !== "identificacion-del-titular"),
];

function renderBlocks(blocks: Block[]) {
  const out: React.ReactNode[] = [];
  let list: { kind: "ul" | "ol"; items: string[] } | null = null;
  const flush = () => {
    if (!list) return;
    const Tag = list.kind;
    out.push(
      <Tag key={`l${out.length}`} className={list.kind === "ul" ? "mb-4 list-disc pl-5 text-ink-2" : "mb-4 list-decimal pl-5 text-ink-2"}>
        {list.items.map((t) => (
          <li key={t} className="mb-1.5 leading-relaxed">
            {t}
          </li>
        ))}
      </Tag>
    );
    list = null;
  };

  blocks.forEach((b, i) => {
    if (b.type === "bullet" || b.type === "numbered") {
      const kind = b.type === "bullet" ? "ul" : "ol";
      if (!list || list.kind !== kind) {
        flush();
        list = { kind, items: [] };
      }
      list.items.push(b.text);
      return;
    }
    flush();
    if (b.type === "p") out.push(<p key={i}>{b.text}</p>);
    else if (b.type === "subheading")
      out.push(
        <h3 key={i} className="mb-2 mt-6 font-semibold text-fg">
          {b.text}
        </h3>
      );
    else if (b.type === "label")
      out.push(
        <p key={i} className="font-semibold text-fg">
          {b.text}
        </p>
      );
    else if (b.type === "info" && b.info)
      out.push(
        <dl key={i} className="mb-5 grid gap-px overflow-hidden rounded-md border border-line-subtle bg-line-subtle sm:grid-cols-[12rem_1fr]">
          {b.info.map(([k, v]) => (
            <div key={k} className="contents">
              <dt className="bg-surface-2 px-4 py-2.5 text-sm font-semibold text-ink-2">{k}</dt>
              <dd className="bg-surface px-4 py-2.5 text-fg">{v}</dd>
            </div>
          ))}
        </dl>
      );
  });
  flush();
  return out;
}

export default function LegalNotice() {
  return (
    <LegalShell title="Aviso legal" current="/aviso-legal">
      {ORDERED.map((s) => (
        <section key={s.id} id={s.id} aria-labelledby={`${s.id}-h`} className="scroll-mt-28">
          <h2 id={`${s.id}-h`}>
            {s.number}. {s.title.charAt(0) + s.title.slice(1).toLocaleLowerCase("es-ES")}
          </h2>
          {renderBlocks(s.blocks)}
        </section>
      ))}
    </LegalShell>
  );
}
