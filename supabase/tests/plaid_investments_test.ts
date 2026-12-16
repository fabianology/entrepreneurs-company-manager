import { assert, assertEquals } from "jsr:@std/assert@1";
import { handlers } from "./plaid_serve_stub.ts";
import "../functions/plaid-investments/index.ts";
const [endpoint] = handlers;
const company_id = "67c71a2a-74f5-4c86-80cd-7ad173c17498";
const institution_id = "5d30b70e-e716-4574-b30d-20fbc34b5008";
const account_id = "Broker-A";
const base = { company_id, institution_id, account_id, action: "read" };
const security = { security_id: "sec", ticker_symbol: "ABC", name: "ABC Fund" };
const position = {
  account_id,
  security_id: "sec",
  quantity: 0.25,
  institution_value: 200,
  iso_currency_code: "CAD",
  cost_basis: 123,
};
const trade = {
  account_id,
  security_id: "sec",
  investment_transaction_id: "X",
  date: "2026-01-15",
  type: "sell",
  quantity: -0.5,
  price: 30,
  amount: -15,
  fees: null,
};
type Options = {
  foreign?: boolean;
  noAuth?: boolean;
  cash?: boolean;
  billed?: boolean;
  consent?: boolean;
  pending?: boolean;
  wrongAccount?: boolean;
  holdingsError?: boolean;
  unknown?: boolean;
  noCompany?: boolean;
};
async function run(body: Record<string, unknown>, options: Options = {}) {
  const env = {
    SUPABASE_URL: "https://supabase.test",
    SUPABASE_SERVICE_ROLE_KEY: "private-server-key",
    PLAID_CLIENT_ID: "client",
    PLAID_SECRET: "private-secret",
    PLAID_ENV: "sandbox",
    PLAID_REDIRECT_URI: "https://miloom.co/oauth",
    PLAID_WEBHOOK_URL: "https://supabase.test/webhook",
  };
  const prev = Deno.env.toObject();
  for (const [key, value] of Object.entries(env)) Deno.env.set(key, value);
  const original = globalThis.fetch;
  const calls: { url: URL; body: any }[] = [];
  globalThis.fetch = async (input, init) => {
    const req = new Request(input, init);
    const url = new URL(req.url);
    const path = url.pathname;
    const body = JSON.parse((await req.text()) || "null");
    calls.push({ url, body });
    if (url.hostname === "supabase.test") {
      if (path === "/auth/v1/user") {
        return options.noAuth
          ? Response.json({ message: "bad" }, { status: 401 })
          : Response.json({ id: "owner" });
      }
      if (path === "/rest/v1/companies") {
        return Response.json(options.noCompany ? [] : [{ id: company_id }]);
      }
      if (path === "/rest/v1/plaid_items") {
        return Response.json([{
          access_token: "private-access",
          institutions: {
            user_id: options.foreign ? "guest" : "owner",
            company_id,
            accounts_data: [{ id: account_id }],
          },
        }]);
      }
    }
    if (url.hostname === "sandbox.plaid.com") {
      if (path === "/link/token/create") {
        return Response.json({ link_token: "link-only" });
      }
      if (path === "/accounts/get") {
        return Response.json({
          accounts: [{
            account_id,
            type: options.cash ? "depository" : "investment",
          }],
          item: {
            billed_products: options.billed === false
              ? ["transactions"]
              : ["investments"],
            consented_products: options.consent === false
              ? ["transactions"]
              : ["investments"],
          },
        });
      }
      if (path === "/investments/holdings/get") {
        if (options.holdingsError) {
          return Response.json({
            error_code: "INTERNAL_SERVER_ERROR",
            error_message: "private-access",
          }, { status: 500 });
        }
        return Response.json({
          holdings: [{
            ...position,
            account_id: options.wrongAccount ? "unknown" : account_id,
          }],
          securities: [security],
        });
      }
      if (path === "/investments/transactions/get") {
        if (options.pending) {
          return Response.json({ error_code: "PRODUCT_NOT_READY" }, {
            status: 400,
          });
        }
        return Response.json({
          investment_transactions: [{
            ...trade,
            security_id: options.unknown ? null : "sec",
          }],
          securities: [security],
          total_investment_transactions: 2,
        });
      }
    }
    throw new Error("Unexpected request");
  };
  try {
    const response = await endpoint(
      new Request("https://supabase.test", {
        method: "POST",
        headers: { Authorization: "Bearer viewer" },
        body: JSON.stringify(body),
      }),
    );
    const raw = await response.text();
    assert(!raw.includes("private-"));
    assert(response.headers.get("Cache-Control")?.includes("no-store"));
    const plaid = calls.filter((c) => c.url.hostname === "sandbox.plaid.com");
    assert(
      !plaid.some((c) =>
        c.url.pathname.includes("/refresh") ||
        c.url.pathname === "/transactions/sync"
      ),
    );
    return { json: JSON.parse(raw), code: response.status, calls, plaid };
  } finally {
    globalThis.fetch = original;
    for (const k of Object.keys(env)) {
      if (prev[k] === undefined) Deno.env.delete(k);
      else Deno.env.set(k, prev[k]);
    }
  }
}
Deno.test("Unauthenticated and foreign viewers cannot access Plaid", async () => {
  const denied = await run(base, { noAuth: true });
  assertEquals(denied.code, 401);
  assertEquals(denied.plaid.length, 0);
  const foreign = await run(base, { foreign: true });
  assertEquals(foreign.plaid.length, 0);
  assertEquals((await run({ ...base, account_id: "other" })).plaid.length, 0);
  assertEquals((await run(base, { cash: true })).json.status, "unsupported");
});
Deno.test("New brokerage Link requests only investments and validates owner", async () => {
  const body = { company_id, action: "link" };
  const r = await run(body);
  assertEquals(r.json.mode, "create");
  assertEquals(r.plaid[0].body.products, ["investments"]);
  assertEquals(r.plaid[0].body.redirect_uri, "https://miloom.co/oauth");
  assertEquals(r.plaid[0].body.account_filters.investment.account_subtypes, [
    "all",
  ]);
  assertEquals((await run(body, { noCompany: true })).plaid.length, 0);
});
Deno.test("Existing brokerage requires opt-in or consent before any billable use", async () => {
  const r = await run(base, { billed: false });
  assertEquals(r.json.status, "optIn");
  assertEquals(r.plaid.length, 1);
  const c = await run({ ...base, action: "activate" }, {
    billed: false,
    consent: false,
  });
  assertEquals(c.json.status, "consent");
  assertEquals(c.plaid.length, 1);
  const update = await run({ ...base, action: "link" }, {
    billed: false,
    consent: false,
  });
  assertEquals(update.json.mode, "update");
  assertEquals(update.plaid[1].body.access_token, "private-access");
  assertEquals(update.plaid[1].body.additional_consented_products, [
    "investments",
  ]);
  assertEquals(update.plaid[1].body.products, undefined);
  assertEquals(
    (await run({ ...base, action: "activate" }, { billed: false })).json.status,
    "ready",
  );
});
Deno.test("Account-scoped holdings and trades join securities and page without a second holdings call", async () => {
  const result = await run(base);
  const selection =
    result.calls.find((c) => c.url.pathname === "/rest/v1/plaid_items")!.url
      .searchParams;
  for (
    const [k, v] of Object.entries({
      user_id: "owner",
      company_id,
      institution_id,
      status: "active",
    })
  ) assertEquals(selection.get(k), "eq." + v);
  for (const req of result.plaid.slice(1)) {
    assertEquals(req.body.options.account_ids, [account_id]);
  }
  assertEquals(result.json.holdings[0].ticker, "ABC");
  assertEquals(result.json.holdings[0].costBasis, 123);
  assertEquals(result.json.holdings[0].currency, "CAD");
  assertEquals(result.json.transactions[0].amount, -15);
  assertEquals(result.json.transactions[0].fees, null);
  assertEquals(result.json.nextOffset, 1);
  const next = await run({ ...base, offset: 1, through: result.json.through }, {
    unknown: true,
  });
  assertEquals(next.plaid.length, 2);
  assertEquals(next.plaid[1].body.options.offset, 1);
  assertEquals(next.json.transactions[0].name, null);
  assertEquals(next.json.nextOffset, null);
  assertEquals((await run({ ...base, offset: -1 })).code, 400);
});
Deno.test("A pending history or rejected position never erases the other section or exposes another account", async () => {
  const r = await run(base, { pending: true });
  assertEquals(r.json.holdings.length, 1);
  assertEquals(r.json.activityStatus, "pending");
  assertEquals(r.json.transactions, null);
  for (const options of [{ wrongAccount: true }, { holdingsError: true }]) {
    const partial = await run(base, options);
    assertEquals(partial.json.holdings, null);
    assertEquals(partial.json.holdingsStatus, "unavailable");
    assertEquals(partial.json.transactions.length, 1);
  }
});
