// Edge Function "notify"
// ---------------------------------------------------------------------
// La dispara un Database Webhook de Supabase configurado sobre la tabla
// `pedidos` para los eventos INSERT y UPDATE (ver DEPLOY.md, paso donde
// se configura). Supabase le manda a esta función el registro completo
// antes y después del cambio, y ella decide sola si corresponde avisar
// a alguien y a quién.
//
// Canal de envío desacoplado a propósito (ver enviarNotificacion): hoy
// manda mail con Resend. El día que quieran cambiarlo por un webhook a
// WhatsApp, ese es el único bloque que hay que tocar — el resto de la
// función (qué pasó, a quién le toca enterarse) no cambia.

// Tipos mínimos del payload que manda un Database Webhook de Supabase.
interface WebhookPayload {
  type: "INSERT" | "UPDATE" | "DELETE";
  table: string;
  schema: string;
  record: PedidoRow | null;
  old_record: PedidoRow | null;
}

interface PedidoRow {
  id: string;
  marca_id: string;
  campana: string;
  tipo_pieza_id: string;
  brief: string;
  estado: string;
  ronda_actual: number;
  asignado_a: string | null;
  creado_por: string;
  fecha_necesidad: string;
}

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const RESEND_API_KEY = Deno.env.get("RESEND_API_KEY") ?? "";
const RESEND_FROM = Deno.env.get("RESEND_FROM") ?? "Bajadas de Diseño <onboarding@resend.dev>";
const WEBHOOK_SECRET = Deno.env.get("WEBHOOK_SECRET") ?? "";
const APP_URL = Deno.env.get("APP_URL") ?? "";

// ---------------------------------------------------------------------
// Acceso a la base con la service role key: esta función corre fuera de
// una sesión de usuario, así que necesita el permiso amplio para leer
// perfiles, marcas y tipos de pieza sin chocar contra RLS.
// ---------------------------------------------------------------------
async function supaFetch(path: string, params: Record<string, string>): Promise<any[]> {
  const qs = new URLSearchParams(params).toString();
  const res = await fetch(`${SUPABASE_URL}/rest/v1/${path}?${qs}`, {
    headers: {
      apikey: SERVICE_ROLE_KEY,
      Authorization: `Bearer ${SERVICE_ROLE_KEY}`,
    },
  });
  if (!res.ok) {
    console.error(`Error consultando ${path}:`, res.status, await res.text());
    return [];
  }
  return res.json();
}

async function getProfile(id: string) {
  const rows = await supaFetch("profiles", { id: `eq.${id}`, select: "id,email,nombre,activo", limit: "1" });
  return rows[0] ?? null;
}
async function getMarca(id: string) {
  const rows = await supaFetch("marcas", { id: `eq.${id}`, select: "nombre", limit: "1" });
  return rows[0]?.nombre ?? "Marca";
}
async function getTipoPieza(id: string) {
  const rows = await supaFetch("tipos_pieza", { id: `eq.${id}`, select: "nombre", limit: "1" });
  return rows[0]?.nombre ?? "Pieza";
}

// ---------------------------------------------------------------------
// ÚNICO punto de envío. Hoy: mail por Resend. El día de mañana: cambiar
// esta función por un POST a un webhook de WhatsApp (Twilio, 360dialog,
// etc). Nada más en el archivo necesita cambiar.
// ---------------------------------------------------------------------
async function enviarNotificacion(opts: { to: string; subject: string; html: string }) {
  if (!RESEND_API_KEY) {
    console.warn("RESEND_API_KEY no configurada: se omite el envío de", opts.subject, "a", opts.to);
    return;
  }
  const res = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${RESEND_API_KEY}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      from: RESEND_FROM,
      to: [opts.to],
      subject: opts.subject,
      html: opts.html,
    }),
  });
  if (!res.ok) {
    console.error("Resend devolvió un error:", res.status, await res.text());
  }
}

function emailHTML(titulo: string, lineas: string[], pedidoId: string) {
  const link = APP_URL ? `${APP_URL}?pedido=${pedidoId}` : "";
  return `
    <div style="font-family: sans-serif; max-width: 480px; margin: 0 auto; color: #1e1c1a;">
      <h2 style="margin-bottom: 4px;">${titulo}</h2>
      ${lineas.map((l) => `<p style="margin: 4px 0; color: #444;">${l}</p>`).join("")}
      ${link ? `<p style="margin-top: 20px;"><a href="${link}" style="background:#e8432c;color:#fff;padding:10px 18px;border-radius:8px;text-decoration:none;">Ver pedido</a></p>` : ""}
    </div>
  `;
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") {
    return new Response("Method not allowed", { status: 405 });
  }

  if (WEBHOOK_SECRET) {
    const got = req.headers.get("x-webhook-secret");
    if (got !== WEBHOOK_SECRET) {
      return new Response("Unauthorized", { status: 401 });
    }
  }

  let payload: WebhookPayload;
  try {
    payload = await req.json();
  } catch {
    return new Response("Bad JSON", { status: 400 });
  }

  if (payload.table !== "pedidos" || !payload.record) {
    return new Response("ignorado", { status: 200 });
  }

  const record = payload.record;
  const old = payload.old_record;

  try {
    // --- Caso 1: se asignó una diseñadora (recién creado ya asignado,
    // o pasó de sin asignar a asignado) -----------------------------
    const recienAsignado =
      record.asignado_a &&
      (payload.type === "INSERT" || (old && old.asignado_a !== record.asignado_a));

    if (recienAsignado && record.asignado_a) {
      const disenadora = await getProfile(record.asignado_a);
      if (disenadora?.email) {
        const [marca, tipo] = await Promise.all([getMarca(record.marca_id), getTipoPieza(record.tipo_pieza_id)]);
        await enviarNotificacion({
          to: disenadora.email,
          subject: `Nuevo pedido asignado: ${marca}`,
          html: emailHTML(`Te asignaron un pedido de ${marca}`, [
            `Pieza: ${tipo}`,
            `Necesidad: ${record.fecha_necesidad}`,
            record.campana ? `Campaña: ${record.campana}` : "",
          ].filter(Boolean), record.id),
        });
      }
    }

    // --- Caso 2: pasó a "en_revision" -> avisar al account manager --
    if (payload.type === "UPDATE" && old && old.estado !== "en_revision" && record.estado === "en_revision") {
      const am = await getProfile(record.creado_por);
      if (am?.email) {
        const marca = await getMarca(record.marca_id);
        await enviarNotificacion({
          to: am.email,
          subject: `Pedido en revisión: ${marca}`,
          html: emailHTML(`Un pedido de ${marca} está listo para tu revisión`, [
            `Ronda ${record.ronda_actual}`,
          ], record.id),
        });
      }
    }

    // --- Caso 3: pasó a "cambios_pedidos" -> avisar a la diseñadora --
    if (payload.type === "UPDATE" && old && old.estado !== "cambios_pedidos" && record.estado === "cambios_pedidos") {
      if (record.asignado_a) {
        const disenadora = await getProfile(record.asignado_a);
        if (disenadora?.email) {
          const marca = await getMarca(record.marca_id);
          await enviarNotificacion({
            to: disenadora.email,
            subject: `Te pidieron cambios: ${marca}`,
            html: emailHTML(`Hay cambios pedidos en un pedido de ${marca}`, [
              `Pasa a ronda ${record.ronda_actual}`,
            ], record.id),
          });
        }
      }
    }

    return new Response("ok", { status: 200 });
  } catch (err) {
    console.error("Error procesando notificación:", err);
    // Devolvemos 200 igual: un error de notificación no tiene que hacer
    // reintentar el webhook indefinidamente ni bloquear nada en la app.
    return new Response("error interno, ver logs", { status: 200 });
  }
});
