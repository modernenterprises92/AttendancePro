import { serve } from "https://deno.land/std@0.177.0/http/server.ts";

serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { status: 200 });
  }
  try {
    const webhookUrl = Deno.env.get("SHEETS_WEBHOOK_URL") || "";
    const syncToken = Deno.env.get("SHEETS_SYNC_TOKEN") || "";
    if (!webhookUrl || !syncToken) {
      return new Response(JSON.stringify({ ok: false, error: "Missing secrets" }), { status: 500 });
    }

    const body = await req.json();
    const res = await fetch(webhookUrl, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        token: syncToken,
        defaultBillNo: body.defaultBillNo || "",
        records: Array.isArray(body.records) ? body.records : [body],
      }),
    });

    const data = await res.text();
    return new Response(data, {
      status: res.ok ? 200 : 502,
      headers: { "Content-Type": "application/json" },
    });
  } catch (err) {
    return new Response(JSON.stringify({ ok: false, error: String(err) }), { status: 500 });
  }
});