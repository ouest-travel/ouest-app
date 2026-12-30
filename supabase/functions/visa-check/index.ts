// Visa Check Edge Function
// Looks up what one passport needs to enter one country, through the Travel
// Buddy API. Here rather than in the app so the API key never ships to phones.
//
// Flow:
//   1. Verify the caller's JWT.
//   2. Answer from `visa_rules_cache` when the pair was looked up in the last day.
//   3. Otherwise check the caller's daily allowance, ask the API and cache it.
//
// Required Supabase secrets:
//   RAPIDAPI_KEY — RapidAPI key for the Travel Buddy Visa Requirements API

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

type SupabaseClient = ReturnType<typeof createClient>;

const API_HOST = "visa-requirement.p.rapidapi.com";
const CACHE_TTL_MS = 24 * 60 * 60 * 1000;
const FUNCTION_NAME = "visa-check";
/// New lookups per person per day. Cached answers are free.
const DAILY_LIMIT = 30;

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

// App-level failures go back as 200 with success:false. supabase-swift turns
// any non-2xx into a generic error and the message would be lost.
function failure(error: string): Response {
  return json({ success: false, error });
}

function countryCode(value: unknown): string | null {
  return typeof value === "string" && /^[A-Z]{2}$/.test(value) ? value : null;
}

async function isUnderLimit(admin: SupabaseClient, userId: string): Promise<boolean> {
  const since = new Date(Date.now() - 24 * 60 * 60 * 1000).toISOString();
  const { count, error } = await admin
    .from("ai_usage_log")
    .select("id", { count: "exact", head: true })
    .eq("user_id", userId)
    .eq("function", FUNCTION_NAME)
    .gte("created_at", since);

  if (error) {
    // Fail open, like suggest-places.
    console.error("Rate-limit check failed:", error);
    return true;
  }
  return (count ?? 0) < DAILY_LIMIT;
}

/// The API's `data` object, or null if it has no answer.
async function lookUp(passport: string, destination: string): Promise<unknown | null> {
  const apiKey = Deno.env.get("RAPIDAPI_KEY");
  if (!apiKey) throw new Error("RAPIDAPI_KEY not configured");

  const response = await fetch(`https://${API_HOST}/v2/visa/check`, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "X-RapidAPI-Key": apiKey,
      "X-RapidAPI-Host": API_HOST,
    },
    body: JSON.stringify({ passport, destination }),
  });
  if (!response.ok) throw new Error(`Visa API returned ${response.status}`);

  // An unknown pair comes back as 200 with `error: true` and no data.
  const body = await response.json();
  return body?.error ? null : body?.data ?? null;
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") {
    return json({ error: "Method not allowed" }, 405);
  }

  const authHeader = req.headers.get("Authorization");
  if (!authHeader) {
    return json({ error: "Missing authorization" }, 401);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
  const userClient = createClient(supabaseUrl, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { Authorization: authHeader } },
  });
  const {
    data: { user },
    error: userError,
  } = await userClient.auth.getUser();
  if (userError || !user) {
    return json({ error: "Invalid session" }, 401);
  }

  let body: Record<string, unknown> | null;
  try {
    body = await req.json();
  } catch {
    return json({ error: "Invalid JSON body" }, 400);
  }
  const passport = countryCode(body?.passport);
  const destination = countryCode(body?.destination);
  if (!passport || !destination) {
    return json({ error: "Expected passport and destination as two-letter country codes" }, 400);
  }

  const admin = createClient(supabaseUrl, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

  const { data: cached } = await admin
    .from("visa_rules_cache")
    .select("data, fetched_at")
    .eq("passport", passport)
    .eq("destination", destination)
    .maybeSingle();
  if (cached && Date.now() - new Date(cached.fetched_at as string).getTime() < CACHE_TTL_MS) {
    return json({ success: true, data: cached.data });
  }

  if (!(await isUnderLimit(admin, user.id))) {
    return failure("You've checked a lot of countries today. Try again tomorrow.");
  }

  // Logged before the call: every request uses up quota, even one that fails.
  const { error: logError } = await admin.from("ai_usage_log").insert({
    user_id: user.id,
    function: FUNCTION_NAME,
    input_type: destination,
    success: true,
  });
  if (logError) console.error("Usage log insert failed:", logError);

  try {
    const data = await lookUp(passport, destination);
    if (!data) return failure("There's no visa information for this country.");

    const { error: cacheError } = await admin
      .from("visa_rules_cache")
      .upsert({ passport, destination, data, fetched_at: new Date().toISOString() });
    if (cacheError) console.error("Cache write failed:", cacheError);

    return json({ success: true, data });
  } catch (error) {
    console.error("Visa check error:", error instanceof Error ? error.message : String(error));
    return failure("Couldn't check this country right now. Try again later.");
  }
});
