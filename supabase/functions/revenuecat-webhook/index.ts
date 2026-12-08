// Receives RevenueCat webhooks and keeps public.subscriptions up to date.
// Deploy: supabase functions deploy revenuecat-webhook --no-verify-jwt
// Secret: supabase secrets set REVENUECAT_WEBHOOK_AUTH=<a long random value>
// In RevenueCat (Project settings > Integrations > Webhooks) set the URL of this function and the same value as "Authorization header value".
import { createClient } from 'npm:@supabase/supabase-js@2';

const ENTITLEMENT = Deno.env.get('REVENUECAT_ENTITLEMENT') ?? 'pro';
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const ok = (body: unknown = { ok: true }, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });

Deno.serve(async (req) => {
  const secret = Deno.env.get('REVENUECAT_WEBHOOK_AUTH');
  if (!secret) return ok({ error: 'REVENUECAT_WEBHOOK_AUTH is not set' }, 500);
  const given = (req.headers.get('Authorization') ?? '').replace(/^Bearer\s+/i, '');
  if (given !== secret) return ok({ error: 'unauthorized' }, 401);

  try {
    const { event } = await req.json();
    if (!event) return ok({ ignored: 'no event' });

    // On a transfer the new owner is in transferred_to; otherwise the app user id is the Supabase user id.
    const type: string = event.type;
    const userId: string | undefined = type === 'TRANSFER'
      ? (event.transferred_to ?? []).find((id: string) => UUID.test(id))
      : [event.app_user_id, ...(event.aliases ?? [])].find((id: string) => typeof id === 'string' && UUID.test(id));
    if (!userId) return ok({ ignored: 'no user id' });
    if (type === 'TEST') return ok({ ok: true, test: true });

    const expiresMs: number | null = event.expiration_at_ms ?? null;
    const hasEntitlement = (event.entitlement_ids ?? [event.entitlement_id]).filter(Boolean).includes(ENTITLEMENT);
    // EXPIRATION means the access is over; otherwise access lasts until the end of the paid period.
    const active = type !== 'EXPIRATION' && hasEntitlement && (expiresMs === null || expiresMs > Date.now());
    const willRenew = !['CANCELLATION', 'EXPIRATION', 'BILLING_ISSUE'].includes(type) && active;

    const admin = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
    const { error } = await admin.from('subscriptions').upsert({
      user_id: userId, product_id: event.product_id ?? null, store: event.store ?? null,
      entitlement_active: active, current_period_end: expiresMs ? new Date(expiresMs).toISOString() : null,
      will_renew: willRenew, updated_at: new Date().toISOString(),
    });
    if (error?.code === '23503') return ok({ ignored: 'unknown user' }); // account deleted
    if (error) {
      console.error('subscriptions upsert failed', error.message);
      return ok({ error: error.message }, 500); // RevenueCat retries on non-2xx
    }
    return ok();
  } catch (e) {
    console.error(e);
    return ok({ error: String(e) }, 500);
  }
});
