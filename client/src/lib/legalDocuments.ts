import { select } from "@/lib/publicApi";

export type LegalDocumentType =
  | "terms_of_use"
  | "privacy_information"
  | "audit_terms"
  | "cookie_policy"
  | "contract_terms";

export interface LegalDocument {
  id: string;
  document_type: LegalDocumentType;
  version: string;
  title: string;
  content: string;
  content_hash: string | null;
  effective_from: string;
}

/** Versión vigente de un documento legal (misma consulta que antes, vía PostgREST). */
export async function getCurrentLegalDocument(
  documentType: LegalDocumentType
): Promise<LegalDocument> {
  const now = new Date().toISOString();
  let rows: LegalDocument[];
  try {
    rows = await select<LegalDocument>("legal_documents", {
      select: "id,document_type,version,title,content,content_hash,effective_from",
      document_type: `eq.${documentType}`,
      is_current: "eq.true",
      effective_from: `lte.${now}`,
      or: `(effective_until.is.null,effective_until.gt.${now})`,
      order: "effective_from.desc",
      limit: "1",
    });
  } catch (error) {
    console.error(`Error al consultar el documento legal "${documentType}":`, error);
    throw new Error("No se ha podido cargar el documento legal.");
  }
  if (!rows.length) {
    throw new Error(`No existe una versión vigente del documento "${documentType}".`);
  }
  return rows[0];
}
