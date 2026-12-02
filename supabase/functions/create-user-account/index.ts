import { SESSION_BLOCK_MESSAGE, sessionSecurityBlock } from "../_shared/session_gate.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

/*
 * ============================================================
 * create-user-account
 * ============================================================
 *
 * Alta de cuentas de cliente o de trabajador desde el área de
 * empleados (modira-employee, /employee/accounts). Dirección da de
 * alta clientes y trabajadores; Recursos Humanos (hr.accounts.create,
 * migración 199) solo trabajadores con roles acotados.
 *
 * Flujo:
 *   1. Valida el JWT del trabajador que hace la petición.
 *   2. Comprueba get_account_provisioning_scope() con ese JWT ANTES de
 *      crear nada.
 *   3. Valida los datos (correo, nombre, contraseña inicial, empresa
 *      para clientes, roles para trabajadores, declaración de
 *      mayoría de edad).
 *   4. Crea el usuario de Auth con service_role (correo confirmado y
 *      age_confirmed = 'true'); handle_new_user crea el perfil y, para
 *      clientes, la empresa (migración 180).
 *   5. provision_account (migración 194) revalida al actor, crea el
 *      trabajador y sus roles y registra el alta.
 *   6. Si el paso 5 falla se deshace el alta (empresa creada y usuario).
 *
 * La cuenta queda en pending_legal: la propia persona acepta las
 * Condiciones de Uso y la Información de Privacidad al iniciar sesión
 * por primera vez (portal de clientes o área de empleados).
 */

const SUPABASE_URL = Deno.env.get("SUPABASE_URL");
const SUPABASE_ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY");
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");

if (!SUPABASE_URL || !SUPABASE_ANON_KEY || !SUPABASE_SERVICE_ROLE_KEY) {
  throw new Error("Supabase environment variables are missing");
}

const SUPABASE_URL_CHECKED: string = SUPABASE_URL;
const SUPABASE_ANON_KEY_CHECKED: string = SUPABASE_ANON_KEY;

/* Solo para validar el JWT recibido. */
const authClient = createClient(SUPABASE_URL, SUPABASE_ANON_KEY, {
  auth: { persistSession: false, autoRefreshToken: false },
});

/* SOLO BACKEND: nunca se expone la clave service_role. */
const adminClient = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, {
  auth: { persistSession: false, autoRefreshToken: false },
});

/*
 * ============================================================
 * CORS (mismo criterio fail-closed que el resto de funciones)
 * ============================================================
 */

const allowedOrigins = new Set(
  (Deno.env.get("MODIRA_ALLOWED_ORIGINS") ?? "")
    .split(",")
    .map((origin) => origin.trim())
    .filter(Boolean),
);

const corsHeaders: Record<string, string> = {
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json",
  "Cache-Control": "no-store",
  "Vary": "Origin",
};

function withAllowedOrigin(response: Response, origin: string | null): Response {
  if (origin && allowedOrigins.has(origin)) {
    response.headers.set("Access-Control-Allow-Origin", origin);
  }
  return response;
}

function jsonResponse(body: Record<string, unknown>, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: corsHeaders });
}

/*
 * ============================================================
 * VALIDACIÓN
 * ============================================================
 */

const EMAIL_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const ROLE_CODE_PATTERN = /^[a-z0-9_]{1,64}$/;

type AccountType = "client" | "worker";

type ValidInput = {
  accountType: AccountType;
  email: string;
  fullName: string;
  password: string;
  companyName: string | null;
  roleCodes: string[];
};

function asTrimmedString(value: unknown): string {
  return typeof value === "string" ? value.trim() : "";
}

/* Misma política que la pantalla de nueva contraseña de las apps. */
function passwordProblem(password: string): string | null {
  if (password.length < 10) return "La contraseña debe tener al menos 10 caracteres.";
  if (password.length > 72) return "La contraseña no puede superar 72 caracteres.";
  if (!/[A-Z]/.test(password)) return "La contraseña debe contener al menos una mayúscula.";
  if (!/[a-z]/.test(password)) return "La contraseña debe contener al menos una minúscula.";
  if (!/[0-9]/.test(password)) return "La contraseña debe contener al menos un número.";
  if (!/[^A-Za-z0-9]/.test(password)) {
    return "La contraseña debe contener al menos un carácter especial.";
  }
  return null;
}

function validateInput(body: unknown): { ok: true; value: ValidInput } | { ok: false; error: string } {
  if (typeof body !== "object" || body === null || Array.isArray(body)) {
    return { ok: false, error: "Datos de alta no válidos." };
  }

  const raw = body as Record<string, unknown>;

  const accountType = asTrimmedString(raw.account_type);
  if (accountType !== "client" && accountType !== "worker") {
    return { ok: false, error: "Indica si la cuenta es de cliente o de trabajador." };
  }

  const email = asTrimmedString(raw.email).toLowerCase();
  if (!email || email.length > 254 || !EMAIL_PATTERN.test(email)) {
    return { ok: false, error: "Introduce un correo electrónico válido." };
  }

  const fullName = asTrimmedString(raw.full_name).replace(/\s+/g, " ");
  if (fullName.length < 2 || fullName.length > 120) {
    return { ok: false, error: "El nombre debe tener entre 2 y 120 caracteres." };
  }

  const password = typeof raw.password === "string" ? raw.password : "";
  const problem = passwordProblem(password);
  if (problem) {
    return { ok: false, error: problem };
  }

  if (raw.age_confirmed !== true) {
    return { ok: false, error: "Debes confirmar que la persona es mayor de edad." };
  }

  let companyName: string | null = null;
  let roleCodes: string[] = [];

  if (accountType === "client") {
    companyName = asTrimmedString(raw.company_name).replace(/\s+/g, " ");
    if (companyName.length < 2 || companyName.length > 200) {
      return { ok: false, error: "El nombre de la empresa debe tener entre 2 y 200 caracteres." };
    }
  } else {
    if (!Array.isArray(raw.role_codes)) {
      return { ok: false, error: "Asigna al menos un rol al trabajador." };
    }
    const codes = new Set<string>();
    for (const code of raw.role_codes) {
      const normalized = asTrimmedString(code).toLowerCase();
      if (!ROLE_CODE_PATTERN.test(normalized)) {
        return { ok: false, error: "Algún rol no es válido." };
      }
      codes.add(normalized);
    }
    if (codes.size === 0) {
      return { ok: false, error: "Asigna al menos un rol al trabajador." };
    }
    if (codes.size > 20) {
      return { ok: false, error: "Demasiados roles." };
    }
    roleCodes = [...codes].sort();
  }

  return {
    ok: true,
    value: { accountType, email, fullName, password, companyName, roleCodes },
  };
}

/*
 * ============================================================
 * DESHACER UN ALTA INCOMPLETA
 * ============================================================
 */

async function rollbackCreatedUser(userId: string) {
  try {
    // Empresa creada por handle_new_user (y sus clients) y origen de
    // marketing del registro (migración 195; acotada a altas recientes
    // no completadas).
    const { error: discardError } = await adminClient.rpc(
      "discard_failed_account_provisioning",
      { p_user_id: userId },
    );
    if (discardError) {
      console.error("[create-user-account] Rollback data failed:", discardError.message);
    }

    // Borra en cascada perfil, declaración de edad y trabajador/roles.
    const { error: deleteError } = await adminClient.auth.admin.deleteUser(userId);
    if (deleteError) {
      console.error("[create-user-account] Rollback user failed:", deleteError.message);
    }
  } catch (error) {
    console.error("[create-user-account] Rollback error:", error);
  }
}

/*
 * ============================================================
 * EDGE FUNCTION
 * ============================================================
 */

Deno.serve(async (req) => withAllowedOrigin(await handleRequest(req), req.headers.get("Origin")));

async function handleRequest(req: Request): Promise<Response> {
  if (req.method === "OPTIONS") {
    return new Response("ok", { status: 200, headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed" }, 405);
  }

  try {
    /* 1. Autenticación */
    const authorization = req.headers.get("Authorization");
    if (!authorization?.startsWith("Bearer ")) {
      return jsonResponse({ error: "Inicia sesión para continuar." }, 401);
    }

    const accessToken = authorization.substring("Bearer ".length).trim();
    if (!accessToken) {
      return jsonResponse({ error: "Inicia sesión para continuar." }, 401);
    }

    const { data: { user: actor }, error: actorError } = await authClient.auth.getUser(accessToken);
    if (actorError || !actor) {
      return jsonResponse({ error: "Tu sesión no es válida. Vuelve a iniciar sesión." }, 401);
    }
    if (await sessionSecurityBlock(accessToken)) {
      return jsonResponse({ error: SESSION_BLOCK_MESSAGE }, 403);
    }

    /*
     * 2. Autorización con el JWT del actor (migración 199):
     *    'direction' → clientes y trabajadores con cualquier rol activo;
     *    'hr'        → solo trabajadores y roles acotados;
     *    null        → sin permiso.
     */
    const actorClient = createClient(SUPABASE_URL_CHECKED, SUPABASE_ANON_KEY_CHECKED, {
      global: { headers: { Authorization: `Bearer ${accessToken}` } },
      auth: { persistSession: false, autoRefreshToken: false },
    });

    const { data: scope, error: scopeError } = await actorClient.rpc(
      "get_account_provisioning_scope",
    );

    if (scopeError) {
      console.error("[create-user-account] Scope check failed:", scopeError.message);
      return jsonResponse({ error: "No se han podido comprobar tus permisos." }, 500);
    }

    if (scope !== "direction" && scope !== "hr") {
      return jsonResponse({ error: "No tienes permiso para dar de alta cuentas." }, 403);
    }

    /* 3. Datos */
    let body: unknown;
    try {
      body = await req.json();
    } catch {
      return jsonResponse({ error: "Datos de alta no válidos." }, 400);
    }

    const validation = validateInput(body);
    if (!validation.ok) {
      return jsonResponse({ error: validation.error }, 400);
    }

    const input = validation.value;

    if (scope === "hr" && input.accountType !== "worker") {
      return jsonResponse({ error: "Recursos Humanos solo puede dar de alta trabajadores." }, 403);
    }

    if (input.accountType === "worker") {
      // Roles que este actor puede asignar, leídos con su JWT
      // (migraciones 194 y 199): service_role no tiene SELECT sobre
      // worker_roles.
      const { data: roles, error: rolesError } = await actorClient.rpc(
        "get_account_provisioning_roles",
      );

      if (rolesError) {
        console.error("[create-user-account] Role lookup failed:", rolesError.message);
        return jsonResponse({ error: "No se han podido comprobar los roles." }, 500);
      }

      const activeCodes = new Set(
        ((roles ?? []) as Array<{ role_code: string }>).map((role) => role.role_code),
      );

      if (!input.roleCodes.every((code) => activeCodes.has(code))) {
        return jsonResponse({ error: "Algún rol no existe, está desactivado o no puedes asignarlo." }, 400);
      }
    }

    /* 4. Usuario de Auth */
    const metadata: Record<string, string> = {
      age_confirmed: "true",
      nombre: input.fullName,
    };
    if (input.accountType === "client" && input.companyName) {
      metadata.empresa = input.companyName;
    }

    const { data: created, error: createError } = await adminClient.auth.admin.createUser({
      email: input.email,
      password: input.password,
      email_confirm: true,
      user_metadata: metadata,
    });

    if (createError || !created?.user) {
      const code = (createError as { code?: string } | null)?.code ?? "";
      const message = createError?.message ?? "";

      if (code === "email_exists" || /already (been )?registered|already exists/i.test(message)) {
        return jsonResponse({ error: "Ya existe una cuenta con ese correo electrónico." }, 409);
      }
      if (code === "weak_password") {
        return jsonResponse({ error: "La contraseña no cumple la política de seguridad. Prueba con otra más larga." }, 400);
      }

      console.error("[create-user-account] createUser failed:", code, message);
      return jsonResponse({ error: "No se ha podido crear la cuenta." }, 500);
    }

    const newUserId = created.user.id;

    /* 5. Trabajador, roles y registro del alta */
    const { data: logId, error: provisionError } = await adminClient.rpc("provision_account", {
      p_actor_user_id: actor.id,
      p_user_id: newUserId,
      p_account_type: input.accountType,
      p_display_name: input.fullName,
      p_role_codes: input.roleCodes,
    });

    if (provisionError) {
      console.error("[create-user-account] provision_account failed:", provisionError.message);
      /* 6. Deshacer */
      await rollbackCreatedUser(newUserId);
      const businessCode = ["P0001", "42501", "22023"].includes(String((provisionError as { code?: unknown }).code ?? ""));
      return jsonResponse({ error: (businessCode && provisionError.message) || "No se ha podido completar el alta." }, 400);
    }

    return jsonResponse({
      ok: true,
      user_id: newUserId,
      log_id: logId,
      account_type: input.accountType,
      email: input.email,
    });
  } catch (error) {
    console.error("[create-user-account] Unexpected error:", error);
    return jsonResponse({ error: "No se ha podido crear la cuenta." }, 500);
  }
}
