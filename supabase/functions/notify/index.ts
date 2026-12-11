// يرسل إشعار FCM للطرف الآخر. يستدعيه التطبيق بعد إرسال الرسالة.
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

Deno.serve(async (req) => {
  try {
    const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
    const jwt = req.headers.get("Authorization")?.replace("Bearer ", "") ?? "";
    const { data: auth } = await db.auth.getUser(jwt);
    if (!auth.user) return new Response("unauthorized", { status: 401 });
    const { message_id } = await req.json();

    // ذرّي: كل رسالة تُرسل لها الإشعارات مرة واحدة، ومن مرسلها فقط.
    const { data: msg } = await db.from("messages").update({ notified_at: new Date().toISOString() })
      .eq("id", message_id).eq("sender_id", auth.user.id).is("notified_at", null).is("deleted_at", null)
      .select("conversation_id, body, kind").maybeSingle();
    if (!msg) return new Response("skipped");

    const { data: members } = await db.from("conversation_members").select("user_id")
      .eq("conversation_id", msg.conversation_id).neq("user_id", auth.user.id);
    const recipients = (members ?? []).map((m) => m.user_id);
    if (!recipients.length) return new Response("no recipients");
    const { data: sender } = await db.from("profiles").select("display_name").eq("id", auth.user.id).single();
    const { data: chat } = await db.from("conversations").select("type, title").eq("id", msg.conversation_id).single();
    const labels: Record<string, string> = { image: "📷 صورة", video: "🎥 فيديو", audio: "🎤 رسالة صوتية", file: "📎 ملف" };
    const text = msg.kind === "text" ? [...msg.body].slice(0, 120).join("")
      : msg.kind === "poll" ? `📊 ${[...msg.body].slice(0, 100).join("")}` : labels[msg.kind];
    const name = sender?.display_name ?? "اتواصل معانا";
    // في المجموعات: عنوان الإشعار اسم المجموعة، والمرسل داخل النص
    const isGroup = chat?.type === "group";
    const title = isGroup ? (chat?.title ?? "مجموعة") : name;
    const body = isGroup ? `${name}: ${text}` : text;

    // سجل الإشعارات يُحفظ حتى لو لا يوجد جهاز مسجل
    await db.from("notifications").insert(recipients.map((user_id) => (
      { user_id, conversation_id: msg.conversation_id, message_id, title, body })));

    const { data: devices } = await db.from("device_tokens").select("token").in("user_id", recipients);
    if (!devices?.length) return new Response("no devices");

    const sa = JSON.parse(Deno.env.get("FIREBASE_SERVICE_ACCOUNT")!);
    const access = await googleToken(sa);
    await Promise.all(devices.map(async ({ token }) => {
      const res = await fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, {
        method: "POST",
        headers: { Authorization: `Bearer ${access}`, "Content-Type": "application/json" },
        body: JSON.stringify({ message: {
          token,
          notification: { title, body },
          data: { conversation_id: msg.conversation_id },
          android: { priority: "HIGH", notification: { tag: msg.conversation_id } },
        } }),
      });
      // 404 = التطبيق أُزيل من الجهاز
      if (res.status === 404) await db.from("device_tokens").delete().eq("token", token);
      else if (!res.ok) console.error("fcm", res.status, await res.text());
    }));
    return new Response("ok");
  } catch (e) {
    console.error(e);
    return new Response("error", { status: 500 });
  }
});
