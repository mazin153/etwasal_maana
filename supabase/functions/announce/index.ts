// يرسل إشعار "تحديث جديد" لكل الأجهزة. للمطوّر (جدول admins) فقط، يستدعيه من لوحة المطوّر.
import { createClient } from "npm:@supabase/supabase-js@2";

const b64 = (d: Uint8Array | string) =>
  btoa(String.fromCharCode(...(typeof d === "string" ? new TextEncoder().encode(d) : d)))
    .replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");

async function googleToken(sa: { client_email: string; private_key: string }) {
  const now = Math.floor(Date.now() / 1000);
  const unsigned = b64(JSON.stringify({ alg: "RS256", typ: "JWT" })) + "." + b64(JSON.stringify({
    iss: sa.client_email, scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token", iat: now, exp: now + 3600,
  }));
  const der = Uint8Array.from(atob(sa.private_key.replace(/-----[^-]+-----|\s/g, "")), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey("pkcs8", der, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"]);
  const sig = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(unsigned));
  const res = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: `${unsigned}.${b64(new Uint8Array(sig))}`,
    }),
  });
  if (!res.ok) throw new Error(`google auth ${res.status}`);
  return (await res.json()).access_token as string;
}

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};
const reply = (text: string, status = 200) => new Response(text, { status, headers: cors });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
    const jwt = req.headers.get("Authorization")?.replace("Bearer ", "") ?? "";
    const { data: auth } = await db.auth.getUser(jwt);
    if (!auth.user) return reply("unauthorized", 401);
    const { data: admin } = await db.from("admins").select("user_id").eq("user_id", auth.user.id).maybeSingle();
    if (!admin) return reply("forbidden", 403);
    const { version_code } = await req.json();
    const { data: v } = await db.from("app_versions").select("id, version_name, mandatory")
      .eq("version_code", version_code).maybeSingle();
    if (!v) return reply("version not found", 404);

    const { data: devices } = await db.from("device_tokens").select("token");
    const tokens = [...new Set((devices ?? []).map((d) => d.token))];
    const sa = JSON.parse(Deno.env.get("FIREBASE_SERVICE_ACCOUNT")!);
    const access = await googleToken(sa);
    const title = v.mandatory ? "تحديث إجباري لاتواصل معانا" : "تحديث جديد لاتواصل معانا";
    const text = `الإصدار ${v.version_name} متاح الآن. اضغط للتفاصيل والتحميل.`;
    let sent = 0;
    for (let i = 0; i < tokens.length; i += 50) {
      await Promise.all(tokens.slice(i, i + 50).map(async (token) => {
        const res = await fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, {
          method: "POST",
          headers: { Authorization: `Bearer ${access}`, "Content-Type": "application/json" },
          body: JSON.stringify({ message: {
            token, notification: { title, body: text }, data: { type: "update" },
            android: { priority: "HIGH", notification: { tag: "update" } },
          } }),
        });
        if (res.ok) sent++;
        else if (res.status === 404) await db.from("device_tokens").delete().eq("token", token);
        else console.error("fcm", res.status, await res.text());
      }));
    }
    await db.from("app_versions").update({ announced_at: new Date().toISOString() }).eq("id", v.id);
    return reply(JSON.stringify({ sent, total: tokens.length }));
  } catch (e) {
    console.error(e);
    return reply("error", 500);
  }
});
