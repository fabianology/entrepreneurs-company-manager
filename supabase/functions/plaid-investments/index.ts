import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.39.3";
import {
  PlaidAPIError,
  plaidConfigFromEnvironment,
  plaidRequest,
  plaidWebhookURL,
} from "../_shared/plaid.ts";

// Read through Plaid on demand. No brokerage data is written to the shared
// spending ledger, cached in the database or exposed to delegated viewers.
const respond = (data: unknown, status = 200) =>
  Response.json(data, {
    status,
    headers: { "Cache-Control": "private, no-store" },
  });
const uuid = (x: unknown) =>
  typeof x === "string" &&
  /^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(x);
const number = (value: unknown) =>
  typeof value === "number" && Number.isFinite(value) ? value : null;
const text = (value: unknown) =>
  typeof value === "string" && value.trim() ? value.trim() : null;
const day = (value: Date) => value.toISOString().slice(0, 10);
type Row = Record<string, unknown>;

function normalize(
  data: Record<string, any>,
  key: "holdings" | "investment_transactions",
  account: string,
) {
  if (!Array.isArray(data[key]) || !Array.isArray(data.securities)) {
    throw new Error("Invalid snapshot");
  }
  const securities = new Map<string, Row>();
  for (const security of data.securities) {
    if (security?.security_id) securities.set(security.security_id, security);
  }
  const seen = new Set<string>();
  return data[key].map((row: Row) => {
    if (row.account_id !== account) throw new Error("Unexpected account");
    const holding = key === "holdings";
    const id = text(holding ? row.security_id : row.investment_transaction_id);
    if (!id || seen.has(id)) throw new Error("Invalid row identity");
    seen.add(id);
    const security = securities.get(String(row.security_id));
    const common = {
      id,
      ticker: text(security?.ticker_symbol),
      name: text(security?.name) ?? text(row.name),
      currency: text(row.iso_currency_code) ??
        text(row.unofficial_currency_code),
      quantity: number(row.quantity),
    };
    if (holding) {
      return {
        ...common,
        value: number(row.institution_value),
        price: number(row.institution_price),
        asOf: text(row.institution_price_as_of),
        costBasis: number(row.cost_basis),
      };
    }
    if (!text(row.type) || !/^\d{4}-\d{2}-\d{2}$/.test(String(row.date))) {
      throw new Error("Invalid activity");
    }
    return {
      ...common,
      date: row.date,
      type: row.type,
      subtype: text(row.subtype),
      description: text(row.name),
      price: number(row.price),
      fees: number(row.fees),
      amount: number(row.amount),
      cancels: text(row.cancel_transaction_id),
    };
  });
}

function failure(error: unknown) {
  if (error instanceof PlaidAPIError) {
    switch (error.errorCode) {
      case "ADDITIONAL_CONSENT_REQUIRED":
        return "consent";
      case "ITEM_LOGIN_REQUIRED":
      case "ACCESS_NOT_GRANTED":
        return "reconnect";
      case "PRODUCT_NOT_READY":
        return "pending";
      case "PRODUCTS_NOT_SUPPORTED":
      case "PRODUCT_NOT_SUPPORTED":
      case "NO_INVESTMENT_ACCOUNTS":
      case "INVALID_ACCOUNT_ID":
        return "unsupported";
    }
  }
  return "unavailable";
}

serve(async (request) => {
  if (request.method !== "POST") {
    return respond({ error: "POST required" }, 405);
  }
  const jwt = request.headers.get("Authorization")?.match(/^Bearer (\S+)$/i)
    ?.[1];
  if (!jwt) return respond({ error: "Sign in required" }, 401);
  try {
    const admin = createClient(
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
      { auth: { persistSession: false, autoRefreshToken: false } },
    );
    const { data: { user }, error } = await admin.auth.getUser(jwt);
    if (error || !user) return respond({ error: "Sign in required" }, 401);
    const body = await request.json().catch(() => null);
    const {
      action,
      company_id,
      institution_id,
      account_id,
      offset = 0,
      through,
    } = body ?? {};
    if (
      !uuid(company_id) || !["link", "read", "activate"].includes(action) ||
      !Number.isSafeInteger(offset) || offset < 0 ||
      (offset > 0 && action !== "read")
    ) {
      return respond({ error: "Invalid investment request" }, 400);
    }
    const config = plaidConfigFromEnvironment();
    const link = async (accessToken?: string) => {
      const result = await plaidRequest(config, "/link/token/create", {
        user: { client_user_id: user.id },
        client_name: "Miloom",
        language: "en",
        country_codes: ["US"],
        redirect_uri: Deno.env.get("PLAID_REDIRECT_URI") ||
          "https://miloom.co/oauth",
        ...(accessToken
          ? {
            access_token: accessToken,
            additional_consented_products: ["investments"],
          }
          : {
            products: ["investments"],
            account_filters: { investment: { account_subtypes: ["all"] } },
            webhook: plaidWebhookURL(),
          }),
      });
      if (!result.link_token) throw new Error("Missing link token");
      return respond({
        link_token: result.link_token,
        mode: accessToken ? "update" : "create",
      });
    };

    if (action === "link" && institution_id == null && account_id == null) {
      const company = await admin.from("companies").select("id").eq(
        "id",
        company_id,
      )
        .eq("user_id", user.id).maybeSingle();
      if (!company.data || company.error) {
        return respond({ error: "Company unavailable" }, 404);
      }
      return await link();
    }
    if (!uuid(institution_id) || !text(account_id) || account_id.length > 256) {
      return respond({ error: "Investment account required" }, 400);
    }
    const { data: item, error: itemError } = await admin.from("plaid_items")
      .select(
        "access_token, institutions!inner(user_id,company_id,accounts_data)",
      )
      .eq("user_id", user.id).eq("company_id", company_id).eq(
        "institution_id",
        institution_id,
      )
      .eq("status", "active").maybeSingle();
    const institution = Array.isArray(item?.institutions)
      ? item.institutions[0]
      : item?.institutions;
    if (
      itemError || !item?.access_token || institution?.user_id !== user.id ||
      institution.company_id !== company_id.toLowerCase() ||
      !Array.isArray(institution.accounts_data) ||
      !institution.accounts_data.some((a: Row) =>
        a.id === account_id || a.plaid_account_id === account_id
      )
    ) {
      return respond({ status: "disconnected" });
    }
    const token = { access_token: item.access_token };
    // Verify membership and product state with Plaid, never from client-editable JSON.
    const snapshot = await plaidRequest(config, "/accounts/get", token);
    if (
      !snapshot.accounts?.some((a: Row) =>
        a.account_id === account_id && a.type === "investment"
      )
    ) {
      return respond({ status: "unsupported" });
    }
    if (action === "link") return await link(item.access_token);
    const billed = snapshot.item?.billed_products?.includes("investments");
    const consent = snapshot.item?.consented_products;
    if (!billed) {
      if (Array.isArray(consent) && !consent.includes("investments")) {
        return respond({ status: "consent" });
      }
      if (action !== "activate") return respond({ status: "optIn" });
    }
    const today = day(new Date());
    const end = through ?? today;
    if (
      typeof end !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(end) ||
      end > today ||
      !Number.isFinite(Date.parse(end)) || day(new Date(end)) !== end ||
      Date.parse(today) - Date.parse(end) > 86400000 || (offset && !through)
    ) {
      return respond({ error: "Reload investment activity" }, 400);
    }
    const start = day(new Date(Date.parse(end) - 729 * 86400000));
    const options = { account_ids: [account_id] };
    // Initialize once before reading activity. A pending history must not hide ready positions.
    let holdings = null, holdingsStatus = "ready";
    if (!offset) {
      try {
        const data = await plaidRequest(config, "/investments/holdings/get", {
          ...token,
          options,
        });
        holdings = normalize(data, "holdings", account_id);
      } catch (err) {
        holdingsStatus = failure(err);
        if (["consent", "reconnect", "unsupported"].includes(holdingsStatus)) {
          return respond({ status: holdingsStatus });
        }
      }
    }
    let transactions = null, activityStatus = "ready", nextOffset = null;
    try {
      const data = await plaidRequest(config, "/investments/transactions/get", {
        ...token,
        start_date: start,
        end_date: end,
        options: { ...options, offset, count: 100, async_update: true },
      });
      const rows = normalize(data, "investment_transactions", account_id);
      const total = data.total_investment_transactions;
      if (
        !Number.isSafeInteger(total) || total < 0 ||
        (!rows.length && offset < total)
      ) throw new Error("Invalid page");
      transactions = rows;
      if (offset + rows.length < total) nextOffset = offset + rows.length;
    } catch (err) {
      activityStatus = failure(err);
      if (["consent", "reconnect"].includes(activityStatus)) {
        return respond({ status: activityStatus });
      }
    }
    return respond({
      status: "ready",
      holdingsStatus,
      activityStatus,
      holdings,
      transactions,
      nextOffset,
      through: end,
    });
  } catch (err) {
    // Keep access tokens, raw brokerage payloads and provider messages out of logs and responses.
    return respond({
      error: "Could not load investments",
      status: failure(err),
    }, 502);
  }
});
