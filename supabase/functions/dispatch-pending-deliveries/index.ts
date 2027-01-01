// SafiNet pending-delivery dispatcher.
// Invoke only from a trusted scheduler. It never reads or returns card codes.
const required = ["SUPABASE_URL", "SUPABASE_SERVICE_ROLE_KEY", "DELIVERY_WORKER_SECRET"];
const env = (name: string) => Deno.env.get(name)?.trim() ?? "";
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json", "cache-control": "no-store" } });

function constantTimeEqual(a: string, b: string) {
  if (a.length !== b.length) return false;
  let mismatch = 0;
  for (let i = 0; i < a.length; i++) mismatch |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return mismatch === 0;
}

Deno.serve(async (request) => {
  if (request.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  const missing = required.filter((key) => !env(key));
  if (missing.length) return json({ error: "dispatcher_not_configured", missing }, 503);
  if (!constantTimeEqual(request.headers.get("x-safinet-worker-secret") ?? "", env("DELIVERY_WORKER_SECRET"))) {
    return json({ error: "unauthorized" }, 401);
  }

  try {
    const base = env("SUPABASE_URL").replace(/\/$/, "");
    const serviceKey = env("SUPABASE_SERVICE_ROLE_KEY");
    const list = await fetch(`${base}/rest/v1/customer_deliveries?select=id&status=eq.pending&order=created_at.asc&limit=10`, {
      headers: { apikey: serviceKey, authorization: `Bearer ${serviceKey}` },
    });
    if (!list.ok) return json({ error: "queue_read_failed", status: list.status }, 502);
    const rows = await list.json();
    if (!Array.isArray(rows)) return json({ error: "invalid_queue_response" }, 502);

    const results: Array<{ delivery_id: string; status: string }> = [];
    for (const row of rows) {
      if (typeof row?.id !== "string") continue;
      const response = await fetch(`${base}/functions/v1/dispatch-customer-delivery`, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          apikey: serviceKey,
          authorization: `Bearer ${serviceKey}`,
          "x-safinet-worker-secret": env("DELIVERY_WORKER_SECRET"),
        },
        body: JSON.stringify({ delivery_id: row.id }),
      });
      const result = await response.json().catch(() => null);
      results.push({ delivery_id: row.id, status: typeof result?.status === "string" ? result.status : response.ok ? "unknown" : "failed" });
    }
    return json({ scanned: rows.length, processed: results.length, results });
  } catch {
    return json({ error: "dispatcher_failed" }, 500);
  }
});
