import { LegalDocPage } from "@/site/components/Legal";

/* Texto vigente en Supabase: legal_documents.document_type = "terms_of_use". */
export default function TermsOfService() {
  return <LegalDocPage type="terms_of_use" title="Términos y condiciones" path="/terminos" />;
}
