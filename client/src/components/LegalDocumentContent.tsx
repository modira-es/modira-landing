/*
 * Renderiza el texto plano de un documento legal (legal_documents.content):
 * párrafos separados por línea en blanco; los encabezados numerados o en
 * mayúsculas se muestran como <h2>. El texto no se modifica.
 */

interface LegalDocumentContentProps {
  content: string;
}

interface ContentBlock {
  type: "heading" | "paragraph";
  text: string;
}

function parseLegalContent(content: string): ContentBlock[] {
  const normalizedContent = content.replace(/\r\n/g, "\n").replace(/\r/g, "\n").trim();
  if (!normalizedContent) return [];

  return normalizedContent
    .split(/\n\s*\n/)
    .map((paragraph) => paragraph.trim())
    .filter(Boolean)
    .map((text) => {
      const isNumberedHeading =
        /^\d+(?:\.\d+)*\.?\s+\S/.test(text) && text.length < 180 && !text.includes("\n");
      const isUppercaseHeading =
        text.length < 140 &&
        !text.includes("\n") &&
        /[A-ZÁÉÍÓÚÜÑ]/.test(text) &&
        text === text.toLocaleUpperCase("es-ES");
      return { type: isNumberedHeading || isUppercaseHeading ? "heading" : "paragraph", text };
    });
}

export default function LegalDocumentContent({ content }: LegalDocumentContentProps) {
  const blocks = parseLegalContent(content);
  return (
    <div>
      {blocks.map((block, index) =>
        block.type === "heading" ? (
          <h2 key={`${index}-${block.text}`}>{block.text}</h2>
        ) : (
          <p key={`${index}-${block.text}`} className="whitespace-pre-line">
            {block.text}
          </p>
        )
      )}
    </div>
  );
}
