// Contact form handler: validates the message and emails it through Resend.
// Deploy with: supabase functions deploy contact --no-verify-jwt
// Secret needed: RESEND_API_KEY
const TO = "contact@wickeddossier.com";
const FROM = "Wicked Dossier <contact@wickeddossier.com>";
const ORIGINS = ["https://wickeddossier.com", "https://www.wickeddossier.com"];
const TOPICS = ["Bug report", "Data correction", "Suggestion", "Account or data deletion", "Other"];

const esc = (s: string) =>
  s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");

Deno.serve(async (req) => {
  const origin = req.headers.get("origin") || "";
  const cors = {
    "Access-Control-Allow-Origin": ORIGINS.includes(origin) ? origin : ORIGINS[0],
    "Access-Control-Allow-Headers": "content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
  };
  const reply = (status: number, body: Record<string, unknown>) =>
    new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  if (req.method !== "POST") return reply(405, { error: "Method not allowed" });
  if (!ORIGINS.includes(origin)) return reply(403, { error: "Forbidden" });

  let d: Record<string, unknown>;
  try { d = await req.json(); } catch { return reply(400, { error: "Invalid request" }); }

  // Spam traps: hidden field must be empty, and the form must have been open at least 3 seconds.
  if (typeof d.website === "string" && d.website !== "") return reply(200, { ok: true });
  if (typeof d.elapsed === "number" && d.elapsed < 3000) return reply(200, { ok: true });

  const name = String(d.name ?? "").trim().slice(0, 100);
  const email = String(d.email ?? "").trim().slice(0, 200);
  const topic = String(d.topic ?? "");
  const message = String(d.message ?? "").trim();

  if (!name) return reply(400, { error: "Please enter your name." });
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) return reply(400, { error: "Please enter a valid email address." });
  if (!TOPICS.includes(topic)) return reply(400, { error: "Please choose a topic." });
  if (message.length < 10) return reply(400, { error: "Please write a little more." });
  if (message.length > 5000) return reply(400, { error: "Message is too long (5000 characters max)." });

  const key = Deno.env.get("RESEND_API_KEY");
  if (!key) return reply(500, { error: "Contact form is not set up yet." });

  const html = `<p><strong>${esc(name)}</strong> &lt;${esc(email)}&gt;<br>Topic: ${esc(topic)}</p>` +
    `<p style="white-space:pre-wrap">${esc(message)}</p>`;
  const r = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      from: FROM, to: [TO], reply_to: email,
      subject: `[Wicked Dossier] ${topic} from ${name.replace(/[\r\n]/g, " ")}`,
      html, text: `${name} <${email}>\nTopic: ${topic}\n\n${message}`,
    }),
  });
  if (!r.ok) return reply(502, { error: "Could not send your message. Please email contact@wickeddossier.com instead." });
  return reply(200, { ok: true });
});
