import { LegalDocPage } from "@/site/components/Legal";

/* Texto vigente en Supabase: legal_documents.document_type = "audit_terms". */
export default function AuditConditions() {
  return <LegalDocPage type="audit_terms" title="Condiciones de la auditoría gratuita" path="/condiciones-auditoria-gratuita" />;
}
