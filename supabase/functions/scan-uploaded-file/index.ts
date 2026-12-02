import { SESSION_BLOCK_MESSAGE, sessionSecurityBlock } from "../_shared/session_gate.ts";
// ============================================================
// scan-uploaded-file
//
// Cuarentena y validación de archivos subidos a Storage.
//
// Flujo:
//   1. El navegador sube el archivo a un bucket privado (las policies
//      de Storage ya exigen permiso y ruta válida).
//   2. Mientras no exista un resultado "clean" en public.file_scan_results,
//      la policy RESTRICTIVE `file_scan_quarantine_select` impide que
//      nadie salvo quien lo subió pueda leerlo o firmar URLs (cuarentena).
//   3. El navegador llama a esta función con { bucket, path }.
//   4. La función descarga el objeto con service_role y comprueba:
//        - que quien llama es quien lo subió (owner) y su cuenta está activa;
//        - límites de frecuencia y de cuota de almacenamiento;
//        - tamaño, extensión y nombre (doble extensión, traversal, control);
//        - firma real (magic bytes) frente al tipo permitido en el bucket
//          y frente al Content-Type declarado;
//        - PDF: estructura mínima, sin cifrado, sin contenido activo
//          (/JavaScript, /JS, /Launch, /EmbeddedFile, /RichMedia, /XFA,
//          /AA, /SubmitForm, /ImportData, /GoToE), incluidos los objetos
//          dentro de flujos comprimidos, con límite de descompresión
//          (protección frente a bombas de descompresión);
//        - antivirus si hay un motor configurado (ClamAV REST o Cloudmersive).
//   5. Registra el resultado. Si se rechaza, el archivo se elimina.
//
// Modo antivirus (secreto FILE_SCAN_AV_MODE):
//   - "required": sin motor o con error del motor => el archivo NO se publica.
//   - "optional" (por defecto mientras no haya motor contratado): se publica
//     tras la validación estructural y queda registrado av_engine = null,
//     av_status = 'not_configured'. NO equivale a un análisis antivirus.
// ============================================================

import { createClient } from "npm:@supabase/supabase-js@2";
import {
  BUCKET_POLICY,
  KIND_MIME,
  type Kind,
  detectKind,
  inspectImage,
  inspectName,
  inspectPdf,
  sha256Hex,
} from "./validate.ts";

const supabaseUrl = Deno.env.get("SUPABASE_URL");
const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY");
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");

if (!supabaseUrl || !supabaseAnonKey || !serviceRoleKey) {
  throw new Error("Faltan variables de entorno de Supabase");
}

const admin = createClient(supabaseUrl, serviceRoleKey, {
  auth: { autoRefreshToken: false, persistSession: false },
});

// ------------------------------------------------------------
// CORS (allowlist en MODIRA_ALLOWED_ORIGINS)
// ------------------------------------------------------------
const allowedOrigins = new Set(
  (Deno.env.get("MODIRA_ALLOWED_ORIGINS") ?? "")
    .split(",")
    .map((v) => v.trim())
    .filter(Boolean),
);

function corsHeaders(origin: string | null): Record<string, string> {
  const h: Record<string, string> = {
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Access-Control-Max-Age": "600",
    "Vary": "Origin",
    "Cache-Control": "no-store",
    "X-Content-Type-Options": "nosniff",
  };
  if (origin && allowedOrigins.has(origin)) h["Access-Control-Allow-Origin"] = origin;
  return h;
}

function json(body: unknown, status: number, origin: string | null, extra: Record<string, string> = {}) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders(origin), "Content-Type": "application/json", ...extra },
  });
}

// ------------------------------------------------------------
// Antivirus (opcional / obligatorio según FILE_SCAN_AV_MODE)
// ------------------------------------------------------------
type AvResult = { status: "clean" | "infected" | "error" | "not_configured"; engine: string | null; detail?: string };

async function antivirusScan(bytes: Uint8Array<ArrayBuffer>, filename: string): Promise<AvResult> {
  const clamUrl = Deno.env.get("FILE_SCAN_CLAMAV_URL"); // p. ej. https://av.ejemplo.com/v2/scan
  const clamToken = Deno.env.get("FILE_SCAN_CLAMAV_TOKEN");
  const cloudmersiveKey = Deno.env.get("FILE_SCAN_CLOUDMERSIVE_KEY");
  const timeoutMs = 25_000;

  try {
    if (clamUrl) {
      if (!clamUrl.startsWith("https://")) return { status: "error", engine: "clamav", detail: "URL no segura" };
      const form = new FormData();
      form.append("file", new Blob([bytes]), filename);
      const res = await fetch(clamUrl, {
        method: "POST",
        body: form,
        headers: clamToken ? { Authorization: `Bearer ${clamToken}` } : {},
        signal: AbortSignal.timeout(timeoutMs),
        redirect: "error",
      });
      const text = await res.text();
      // ajilach/clamav-rest: 200 limpio, 406 infectado; JSON con Status OK/FOUND.
      if (res.status === 406 || /"(Status|status)"\s*:\s*"FOUND"/.test(text)) {
        return { status: "infected", engine: "clamav", detail: text.slice(0, 200) };
      }
      if (res.ok && /"(Status|status)"\s*:\s*"OK"/.test(text)) return { status: "clean", engine: "clamav" };
      return { status: "error", engine: "clamav", detail: `HTTP ${res.status}` };
    }
    if (cloudmersiveKey) {
      const form = new FormData();
      form.append("inputFile", new Blob([bytes]), filename);
      const res = await fetch("https://api.cloudmersive.com/virus/scan/file/advanced", {
        method: "POST",
        body: form,
        headers: {
          Apikey: cloudmersiveKey,
          allowExecutables: "false",
          allowInvalidFiles: "false",
          allowScripts: "false",
          allowPasswordProtectedFiles: "false",
          allowMacros: "false",
          allowXmlExternalEntities: "false",
          allowInsecureDeserialization: "false",
          allowHtml: "false",
        },
        signal: AbortSignal.timeout(timeoutMs),
        redirect: "error",
      });
      if (!res.ok) return { status: "error", engine: "cloudmersive", detail: `HTTP ${res.status}` };
      const body = await res.json().catch(() => null) as { CleanResult?: boolean } | null;
      if (body?.CleanResult === true) return { status: "clean", engine: "cloudmersive" };
      if (body?.CleanResult === false) return { status: "infected", engine: "cloudmersive" };
      return { status: "error", engine: "cloudmersive", detail: "respuesta no válida" };
    }
    return { status: "not_configured", engine: null };
  } catch (e) {
    return { status: "error", engine: clamUrl ? "clamav" : "cloudmersive", detail: e instanceof Error ? e.name : "error" };
  }
}

// ------------------------------------------------------------
// Handler
// ------------------------------------------------------------
Deno.serve(async (req) => {
  const origin = req.headers.get("Origin");
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: corsHeaders(origin) });
  if (req.method !== "POST") return json({ error: "Método no permitido" }, 405, origin);
  if (origin && !allowedOrigins.has(origin)) return json({ error: "Origen no permitido" }, 403, origin);

  const contentLength = Number(req.headers.get("content-length") ?? "0");
  if (contentLength > 4096) return json({ error: "Solicitud demasiado grande" }, 413, origin);

  const authHeader = req.headers.get("Authorization") ?? "";
  const jwt = authHeader.startsWith("Bearer ") ? authHeader.slice(7) : "";
  if (!jwt) return json({ error: "No autenticado" }, 401, origin);

  const { data: userData, error: userError } = await admin.auth.getUser(jwt);
  const user = userData?.user;
  if (userError || !user) return json({ error: "No autenticado" }, 401, origin);
  if (await sessionSecurityBlock(jwt)) return json({ error: SESSION_BLOCK_MESSAGE }, 403, origin);

  let body: { bucket?: unknown; path?: unknown };
  try {
    const text = await req.text();
    if (text.length > 4096) return json({ error: "Solicitud demasiado grande" }, 413, origin);
    body = JSON.parse(text);
  } catch {
    return json({ error: "JSON no válido" }, 400, origin);
  }

  const bucket = typeof body.bucket === "string" ? body.bucket : "";
  const path = typeof body.path === "string" ? body.path : "";
  const policy = BUCKET_POLICY[bucket];
  if (!policy || !path || path.length > 512) return json({ error: "Archivo no válido" }, 400, origin);

  // Cuenta activa + límite de frecuencia + cuota (todo en la BD, persistente).
  const { data: gate, error: gateError } = await admin.rpc("file_scan_authorize", {
    p_user_id: user.id,
    p_bucket: bucket,
    p_path: path,
  });
  if (gateError) {
    console.error("file_scan_authorize", gateError.code);
    return json({ error: "No se ha podido validar el archivo." }, 500, origin);
  }
  const g = gate as { allowed: boolean; reason?: string; quota_exceeded?: boolean; version?: string | null; retry_after?: number; object_id?: string; size?: number; mimetype?: string };
  if (!g?.allowed) {
    if (g?.reason === "rate_limited") {
      return json({ error: "Demasiadas validaciones de archivos. Inténtalo en unos minutos." }, 429, origin, {
        "Retry-After": String(g.retry_after ?? 60),
      });
    }
    if (g?.reason === "not_found") return json({ error: "Archivo no encontrado" }, 404, origin);
    return json({ error: "No autorizado para validar este archivo." }, 403, origin);
  }

  async function reject(reason: string, sha: string | null, kind: Kind | null, av: AvResult | null) {
    await admin.rpc("file_scan_record", {
      p_bucket: bucket, p_path: path, p_object_id: g.object_id, p_user_id: user!.id,
      p_status: "rejected", p_reason: reason, p_sha256: sha, p_detected_type: kind ? KIND_MIME[kind] : null,
      p_size: g.size ?? null, p_av_status: av?.status ?? null, p_av_engine: av?.engine ?? null,
      p_expected_version: g.version ?? null,
    });
    await admin.storage.from(bucket).remove([path]);
    return json({ status: "rejected", error: reason }, 422, origin);
  }

  if (g.quota_exceeded) {
    // No se borra el archivo: la cuota llena no es culpa de este documento
    // (revisión M2). Queda en cuarentena y la purga lo retira si no se valida.
    return json({ error: "Se ha superado la cuota de almacenamiento de documentos. Contacta con Dirección." }, 507, origin);
  }
  const size = Number(g.size ?? 0);
  if (!Number.isFinite(size) || size <= 0) return reject("El archivo está vacío.", null, null, null);
  if (size > policy.maxBytes) return reject("El archivo supera el tamaño máximo permitido.", null, null, null);

  const { data: blob, error: dlError } = await admin.storage.from(bucket).download(path);
  if (dlError || !blob) return json({ error: "No se ha podido leer el archivo." }, 500, origin);
  const bytes = new Uint8Array(await blob.arrayBuffer());
  if (bytes.length !== size || bytes.length > policy.maxBytes) {
    return reject("El tamaño del archivo no coincide o supera el máximo.", null, null, null);
  }

  const sha = await sha256Hex(bytes);
  const kind = detectKind(bytes);
  if (!kind || !policy.kinds.includes(kind)) {
    return reject("El contenido real del archivo no corresponde a un tipo permitido.", sha, kind, null);
  }
  if (g.mimetype && g.mimetype !== KIND_MIME[kind]) {
    return reject("El tipo declarado no coincide con el contenido real del archivo.", sha, kind, null);
  }
  const nameIssue = inspectName(path, kind);
  if (nameIssue) return reject(nameIssue, sha, kind, null);

  const structural = kind === "pdf" ? await inspectPdf(bytes) : inspectImage(bytes, kind);
  if (structural) return reject(structural, sha, kind, null);

  const avMode = (Deno.env.get("FILE_SCAN_AV_MODE") ?? "optional").toLowerCase();
  const av = await antivirusScan(bytes, path.split("/").pop() ?? "file");
  if (av.status === "infected") return reject("El antivirus ha detectado contenido malicioso.", sha, kind, av);
  if (avMode === "required" && av.status !== "clean") {
    return reject("No se ha podido completar el análisis antivirus. Inténtalo más tarde.", sha, kind, av);
  }

  const { error: recError } = await admin.rpc("file_scan_record", {
    p_bucket: bucket, p_path: path, p_object_id: g.object_id, p_user_id: user.id,
    p_status: "clean", p_reason: null, p_sha256: sha, p_detected_type: KIND_MIME[kind],
    p_size: size, p_av_status: av.status, p_av_engine: av.engine,
    p_expected_version: g.version ?? null,
  });
  if (recError) {
    console.error("file_scan_record", recError.code);
    return json({ error: "No se ha podido registrar la validación." }, 500, origin);
  }

  return json({ status: "clean", sha256: sha, antivirus: av.status }, 200, origin);
});
