// file-scan-purge (auditoría 2026-12-01, revisión M1/M2).
//
// La invoca solo pg_cron cada 10 minutos con un secreto guardado en Vault
// (x-modira-cron-secret). Borra por la API de Storage los archivos subidos por
// usuarios que no han superado el escáner en 30 minutos: así ninguna URL
// firmada de un archivo sin validar sigue funcionando y la basura no consume
// la cuota global. verify_jwt = false porque la llama la BD, no un usuario.
import { createClient } from "npm:@supabase/supabase-js@2";

const url = Deno.env.get("SUPABASE_URL");
const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
if (!url || !key) throw new Error("Faltan variables de entorno de Supabase");
const admin = createClient(url, key, { auth: { autoRefreshToken: false, persistSession: false } });

const json = (body: unknown, status: number) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json", "Cache-Control": "no-store" } });

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "Método no permitido" }, 405);
  const secret = req.headers.get("x-modira-cron-secret") ?? "";
  if (secret.length < 32 || secret.length > 200) return json({ error: "No autorizado" }, 401);
  const { data: ok, error: verifyError } = await admin.rpc("file_scan_verify_purge_secret", { p_secret: secret });
  if (verifyError || ok !== true) return json({ error: "No autorizado" }, 401);

  const { data: stale, error } = await admin.rpc("file_scan_stale_objects", { p_limit: 200 });
  if (error) {
    console.error("file_scan_stale_objects", error.code);
    return json({ error: "No se ha podido listar" }, 500);
  }
  let removed = 0;
  for (const o of (stale ?? []) as Array<{ bucket_id: string; name: string; object_id: string; owner_id: string }>) {
    const { error: rmError } = await admin.storage.from(o.bucket_id).remove([o.name]);
    if (rmError) { console.error("remove", o.bucket_id, rmError.message); continue; }
    removed++;
    await admin.rpc("file_scan_record", {
      p_bucket: o.bucket_id, p_path: o.name, p_object_id: o.object_id, p_user_id: o.owner_id,
      p_status: "rejected", p_reason: "No se validó en 30 minutos: eliminado automáticamente.",
      p_sha256: null, p_detected_type: null, p_size: null, p_av_status: null, p_av_engine: null,
      p_expected_version: null,
    });
  }
  return json({ removed }, 200);
});
