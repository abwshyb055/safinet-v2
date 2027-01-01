// SafiNet customer delivery worker — server-side only.
// Configure the required secrets in Supabase Edge Function settings; never commit them.
const required = ["SUPABASE_URL", "SUPABASE_SERVICE_ROLE_KEY", "DELIVERY_WORKER_SECRET", "WHATSAPP_PHONE_NUMBER_ID", "WHATSAPP_ACCESS_TOKEN", "WHATSAPP_TEMPLATE_NAME", "WHATSAPP_TEMPLATE_LANGUAGE"];
const env = (name: string) => Deno.env.get(name)?.trim() ?? "";
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json", "cache-control": "no-store" } });

async function rpc(name: string, args: Record<string, unknown>) {
  const response = await fetch(`${env("SUPABASE_URL")}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: { "content-type": "application/json", apikey: env("SUPABASE_SERVICE_ROLE_KEY"), authorization: `Bearer ${env("SUPABASE_SERVICE_ROLE_KEY")}` },
    body: JSON.stringify(args),
  });
  const body = await response.json().catch(() => null);
  if (!response.ok) throw new Error(`database_${name}_${response.status}`);
  return body;
}

function constantTimeEqual(a: string, b: string) {
  if (a.length !== b.length) return false;
  let mismatch = 0;
  for (let i = 0; i < a.length; i++) mismatch |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return mismatch === 0;
}

Deno.serve(async (request) => {
  if (request.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  const missing = required.filter((key) => !env(key));
  if (missing.length) return json({ error: "worker_not_configured", missing }, 503);
  const suppliedSecret = request.headers.get("x-safinet-worker-secret") ?? "";
  if (!constantTimeEqual(suppliedSecret, env("DELIVERY_WORKER_SECRET"))) {
    return json({ error: "unauthorized" }, 401);
  }

  let deliveryId = "";
  let attemptNo = 0;
  let providerAccepted = false;
  try {
    const input = await request.json();
    deliveryId = typeof input?.delivery_id === "string" ? input.delivery_id : "";
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(deliveryId)) {
      return json({ error: "invalid_delivery_id" }, 400);
    }

    const claim = await rpc("claim_customer_delivery", { p_delivery_id: deliveryId });
    if (!claim || claim.status !== "processing" || !Number.isInteger(claim.attempt_no)) {
      return json({ status: claim?.status ?? "not_claimed", reason: claim?.reason ?? null }, 409);
    }
    attemptNo = claim.attempt_no;

    const payload = await rpc("get_customer_delivery_payload", { p_delivery_id: deliveryId, p_attempt_no: attemptNo });
    if (!payload || payload.delivery_id !== deliveryId || payload.attempt_no !== attemptNo ||
        !payload.customer_phone || !Array.isArray(payload.paid_codes) || !Array.isArray(payload.bonus_codes)) {
      throw new Error("invalid_delivery_payload");
    }

    // The approved Meta template must have six BODY placeholders in this exact order.
    // Keep the full card-code message out of logs and function responses.
    const bodyParams = [
      payload.package_name,
      String(payload.paid_quantity),
      payload.paid_codes.join("\n"),
      String(payload.bonus_quantity),
      payload.bonus_codes.join("\n"),
      String(payload.total_amount),
    ];
    const graphVersion = env("WHATSAPP_GRAPH_API_VERSION") || "v23.0";
    const endpoint = `https://graph.facebook.com/${graphVersion}/${env("WHATSAPP_PHONE_NUMBER_ID")}/messages`;
    const sent = await fetch(endpoint, {
      method: "POST",
      headers: { authorization: `Bearer ${env("WHATSAPP_ACCESS_TOKEN")}`, "content-type": "application/json" },
      body: JSON.stringify({
        messaging_product: "whatsapp",
        recipient_type: "individual",
        to: String(payload.customer_phone).replace(/[^0-9]/g, ""),
        type: "template",
        template: {
          name: env("WHATSAPP_TEMPLATE_NAME"),
          language: { code: env("WHATSAPP_TEMPLATE_LANGUAGE") },
          components: [{ type: "body", parameters: bodyParams.map((text) => ({ type: "text", text })) }],
        },
      }),
    });
    const result = await sent.json().catch(() => null);
    if (!sent.ok) {
      const providerCode = String(result?.error?.code ?? `http_${sent.status}`).slice(0, 120);
      await rpc("finish_customer_delivery", { p_delivery_id: deliveryId, p_attempt_no: attemptNo, p_status: "failed", p_provider_reference: null, p_error_code: providerCode });
      return json({ status: "failed", error_code: providerCode }, 502);
    }
    const providerReference = result?.messages?.[0]?.id;
    if (typeof providerReference !== "string" || !providerReference) {
      await rpc("finish_customer_delivery", { p_delivery_id: deliveryId, p_attempt_no: attemptNo, p_status: "failed", p_provider_reference: null, p_error_code: "provider_missing_message_id" });
      return json({ status: "failed", error_code: "provider_missing_message_id" }, 502);
    }
    providerAccepted = true;
    providerAccepted = true;
    await rpc("finish_customer_delivery", { p_delivery_id: deliveryId, p_attempt_no: attemptNo, p_status: "sent", p_provider_reference: providerReference, p_error_code: null });
    return json({ status: "sent", delivery_id: deliveryId });
  } catch (error) {
    const message = error instanceof Error ? error.message : "worker_error";
    // If Meta accepted the message but recording the result failed, leave the
    // row processing for manual reconciliation. Never mark it retryable: that
    // could send the same customer message twice.
    if (deliveryId && attemptNo > 0 && !providerAccepted) {
      try {
        await rpc("finish_customer_delivery", { p_delivery_id: deliveryId, p_attempt_no: attemptNo, p_status: "failed", p_provider_reference: null, p_error_code: message.slice(0, 120) });
      } catch { /* preserve the original failure; database state remains visible for operator review */ }
    }
    return json({ error: "delivery_worker_failed", detail: providerAccepted ? "provider_accepted_result_needs_reconciliation" : message }, 500);
  }
});
