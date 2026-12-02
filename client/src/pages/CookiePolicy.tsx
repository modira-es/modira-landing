import { LegalDocPage } from "@/site/components/Legal";

/* Texto vigente en Supabase: legal_documents.document_type = "cookie_policy". */
export default function CookiePolicy() {
  return <LegalDocPage type="cookie_policy" title="Política de cookies" path="/politica-cookies" />;
}
