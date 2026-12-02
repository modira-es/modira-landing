// super-function: RETIRADA (auditoría de seguridad 2026-12-01, S-01).
//
// Era un flujo de pago antiguo, huérfano (ninguna app la usa), que creaba
// sesiones de Stripe sin acuse documental ni factura fiscal, con CORS "*"
// y sin comprobar el estado de la cuenta. Se sustituye por este stub que
// no hace nada y responde 410 Gone. El código original está en
// backups/edge-functions/super-function-v16/. Para eliminarla del todo:
//   supabase functions delete super-function --project-ref <ref>
Deno.serve(() =>
  new Response(JSON.stringify({ error: "Este servicio ya no está disponible." }), {
    status: 410,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store" },
  })
);
