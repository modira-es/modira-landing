import { LegalDocPage } from "@/site/components/Legal";

/* Texto vigente en Supabase: legal_documents.document_type = "privacy_information". */
export default function PrivacyPolicy() {
  return <LegalDocPage type="privacy_information" title="Política de privacidad" path="/politica-privacidad" />;
}
